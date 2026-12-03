-- 0010: sample (demo) listings are labelled, cannot be booked, rank below real places,
-- and drop off the site by themselves once 5 real places are showing (live or unclaimed).

-- How many real places guests can see. Demo places hide once this reaches 5.
create or replace function demo_visible() returns boolean language sql stable security definer set search_path = public as
$$ select (select count(*) from properties where not is_demo and status in ('published', 'unclaimed')) < 5 $$;
grant execute on function demo_visible() to anon, authenticated;

-- Result cards carry is_demo (new last column) and leave out demo places once real ones take over.
create or replace view v_room_cards with (security_invoker = true) as
 SELECT r.id AS room_id, r.property_id, r.name AS room_name, r.kind AS room_kind, r.price_per_night, r.cleaning_fee,
    r.max_guests, r.beds, r.bathrooms, r.min_nights, r.max_nights,
    p.name AS property_name, p.slug AS property_slug, p.kind AS property_kind, p.area_hint, p.lat, p.lng,
    p.rating_avg, p.rating_count, p.subdomain, p.created_at AS listed_at, p.cancellation_policy,
    a.id AS area_id, a.slug AS area_slug, a.name AS area_name, s.slug AS state_slug, s.short_name AS state_name,
    (( SELECT count(*) FROM rooms r2 WHERE r2.property_id = p.id AND r2.status = 'published'::room_status))::integer AS rooms_in_property,
    (( SELECT count(*) FROM room_photos ph WHERE ph.room_id = r.id))::integer AS photo_count,
    ( SELECT COALESCE(jsonb_agg(jsonb_build_object('url', x.url, 'scene', x.scene, 'caption', x.caption, 'media_type', x.media_type)
                      ORDER BY (x.media_type = 'video'), x."position"), '[]'::jsonb)
        FROM ( SELECT ph.url, ph.scene, ph.caption, ph.media_type, ph."position"
                 FROM room_photos ph WHERE ph.room_id = r.id
                ORDER BY (ph.media_type = 'video'), ph."position" LIMIT 5) x) AS photos,
    COALESCE(( SELECT array_agg(v.amenity_key ORDER BY v.sort) FROM v_room_amenities v
                WHERE v.room_id = r.id AND v.state = 'included'::amenity_state), '{}'::text[]) AS included_keys,
    COALESCE(( SELECT jsonb_object_agg(v.amenity_key, jsonb_build_object('state', v.state, 'spec_value', v.spec_value, 'note', v.note, 'extra_cost_ngn', v.extra_cost_ngn))
                 FROM v_room_amenities v WHERE v.room_id = r.id AND v.state IS NOT NULL), '{}'::jsonb) AS amenities,
    p.is_demo
   FROM rooms r
     JOIN properties p ON p.id = r.property_id
     JOIN areas a ON a.id = p.area_id
     JOIN states s ON s.id = a.state_id
  WHERE r.status = 'published'::room_status AND p.status = 'published'::property_status
    AND (NOT p.is_demo OR demo_visible());

create or replace view v_unclaimed_places with (security_invoker = true) as
 SELECT p.id, p.name, p.slug, p.kind, p.area_hint, p.lat, p.lng, a.slug AS area_slug, a.name AS area_name, s.slug AS state_slug, p.is_demo
   FROM properties p
     JOIN areas a ON a.id = p.area_id
     JOIN states s ON s.id = a.state_id
  WHERE p.status = 'unclaimed'::property_status
    AND (NOT p.is_demo OR demo_visible());

-- Real places first, then samples, within the chosen sort.
create or replace function search_rooms(p_area text DEFAULT NULL::text, p_q text DEFAULT NULL::text, p_check_in date DEFAULT NULL::date, p_check_out date DEFAULT NULL::date,
  p_guests integer DEFAULT NULL::integer, p_min integer DEFAULT NULL::integer, p_max integer DEFAULT NULL::integer, p_amenities text[] DEFAULT '{}'::text[],
  p_kind room_kind DEFAULT NULL::room_kind, p_sort text DEFAULT 'recommended'::text, p_limit integer DEFAULT 24, p_offset integer DEFAULT 0,
  p_state text DEFAULT NULL::text, p_near_lat numeric DEFAULT NULL::numeric, p_near_lng numeric DEFAULT NULL::numeric)
 returns setof v_room_cards language sql stable set search_path = public as
$$
  select c.*
  from v_room_cards c
  where (p_state is null or c.state_slug = p_state)
    and (p_area is null or c.area_slug = p_area)
    and (p_q is null or c.property_name ilike '%' || p_q || '%' or c.room_name ilike '%' || p_q || '%' or c.area_name ilike '%' || p_q || '%')
    and (p_guests is null or c.max_guests >= p_guests)
    and (p_min is null or c.price_per_night >= p_min)
    and (p_max is null or c.price_per_night <= p_max)
    and (p_kind is null or c.room_kind = p_kind)
    and c.included_keys @> coalesce(p_amenities, '{}')
    and (p_check_in is null or p_check_out is null or not room_has_conflict(c.room_id, p_check_in, p_check_out))
  order by
    c.is_demo asc,
    case when p_sort = 'nearest' and p_near_lat is not null and c.lat is not null
      then power(c.lat - p_near_lat, 2) + power((c.lng - p_near_lng) * cos(radians(p_near_lat)), 2) end asc nulls last,
    case p_sort when 'price_asc'  then c.price_per_night end asc  nulls last,
    case p_sort when 'price_desc' then c.price_per_night end desc nulls last,
    case p_sort when 'newest'     then extract(epoch from c.listed_at) end desc nulls last,
    c.rating_avg desc, c.rating_count desc, c.room_id
  limit least(greatest(p_limit, 1), 60) offset greatest(p_offset, 0)
$$;

-- Samples can never be booked, whatever the app or website does.
create or replace function create_booking(p_room_id uuid, p_check_in date, p_check_out date, p_guests integer)
 returns bookings language plpgsql security definer set search_path = public as
$$
declare
  uid uuid := auth.uid(); r rooms; prop properties; q jsonb; b bookings; hold integer; tries integer := 0;
begin
  if uid is null then raise exception 'Sign in to book' using errcode = '28000'; end if;
  select * into r from rooms where id = p_room_id and status = 'published';
  if not found then raise exception 'This room is not available to book'; end if;
  select * into prop from properties where id = r.property_id and status = 'published';
  if not found then raise exception 'This place is not available to book'; end if;
  if prop.is_demo then raise exception 'This is a sample listing and cannot be booked'; end if;
  if prop.owner_id = uid then raise exception 'You cannot book your own place'; end if;

  perform pg_advisory_xact_lock(hashtext(r.property_id::text));
  update bookings set status = 'expired' where property_id = r.property_id and status = 'pending_payment' and expires_at <= now();

  q := quote_stay(p_room_id, p_check_in, p_check_out, p_guests);
  if not (q ->> 'available')::boolean then raise exception 'Those dates are no longer available'; end if;

  hold := setting_num('booking_hold_minutes', 20)::integer;
  loop
    begin
      insert into bookings (code, room_id, property_id, guest_id, check_in, check_out, guests,
                            nightly_ngn, subtotal_ngn, cleaning_fee_ngn, service_fee_ngn, total_ngn, commission_ngn, expires_at)
      values (make_booking_code(), r.id, r.property_id, uid, p_check_in, p_check_out, p_guests,
              (q ->> 'nightly_ngn')::int, (q ->> 'subtotal_ngn')::int, (q ->> 'cleaning_fee_ngn')::int,
              (q ->> 'service_fee_ngn')::int, (q ->> 'total_ngn')::int, (q ->> 'commission_ngn')::int,
              now() + make_interval(mins => hold))
      returning * into b;
      return b;
    exception
      when unique_violation then
        tries := tries + 1;
        if tries > 5 then raise; end if;
      when exclusion_violation then
        raise exception 'Those dates are no longer available';
    end;
  end loop;
end
$$;
