-- 0008: owners can upload short videos (5 MB max), and amenities can be marked "Not disclosed yet".

-- 1. A fourth amenity answer. It counts as answered for the publish gate, and guests see it stated plainly.
alter type amenity_state add value if not exists 'not_disclosed';

-- 2. Media rows can be photos or videos.
alter table room_photos add column if not exists media_type text not null default 'image'
  check (media_type in ('image', 'video'));

-- 3. Bucket: 5 MB per file, photos plus MP4 / MOV / WebM videos.
do $$
begin
  if exists (select 1 from information_schema.tables where table_schema = 'storage' and table_name = 'buckets') then
    update storage.buckets
       set file_size_limit = 5242880,
           allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'video/mp4', 'video/quicktime', 'video/webm']
     where id = 'room-photos';
  end if;
end $$;

-- 4. Publish gate: the 5 items per room can be photos or videos.
create or replace function enforce_room_publish() returns trigger language plpgsql set search_path = public as
$$
declare
  demo boolean; media integer; missing integer; total integer;
begin
  if new.status <> 'published' then return new; end if;
  select is_demo into demo from properties where id = new.property_id;

  select count(*) into media from room_photos p
   where p.room_id = new.id
     and (demo or p.url is not null);
  if media < 5 then
    raise exception 'A room needs at least 5 photos or videos before it can be published (has %)', media using errcode = 'P0001';
  end if;

  select count(*) into total from amenity_catalog;
  select count(*) into missing from v_room_amenities v where v.room_id = new.id and v.state is null;
  if missing > 0 then
    raise exception 'Answer all % amenities before publishing (% still unanswered). "Not disclosed yet" counts as an answer.', total, missing using errcode = 'P0001';
  end if;
  return new;
end
$$;
