-- 0009: result cards and listing headers learn which items are videos. Photos come first, so the cover is always a still.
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
                 FROM v_room_amenities v WHERE v.room_id = r.id AND v.state IS NOT NULL), '{}'::jsonb) AS amenities
   FROM rooms r
     JOIN properties p ON p.id = r.property_id
     JOIN areas a ON a.id = p.area_id
     JOIN states s ON s.id = a.state_id
  WHERE r.status = 'published'::room_status AND p.status = 'published'::property_status;
