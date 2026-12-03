"use client";
import { useState } from "react";
import { MAX_MEDIA_BYTES, MIN_PHOTOS, VIDEO_TYPES, deletePhoto, setCoverPhoto, uploadRoomPhoto, type HostPhoto } from "@spotted/core";
import { Icon } from "@/components/Icon";
import { resizeImage } from "@/lib/resize";
import type { TabProps } from "../ListingEditor";

export function PhotosTab({ b, reload, db, onNext }: TabProps) {
  const [room, setRoom] = useState(b.rooms[0]?.id ?? "");
  const [busy, setBusy] = useState("");
  const [err, setErr] = useState("");
  if (!b.rooms.length) return <section className="stack gap-4"><h2>Photos</h2><p className="notice">Add a room first, then its photos.</p></section>;
  const photos = b.photos.filter((p) => p.room_id === room).sort((x, y) => x.position - y.position);
  const r = b.rooms.find((x) => x.id === room);

  async function add(files: FileList | null) {
    if (!files?.length) return;
    setErr("");
    let pos = photos.length;
    const list = [...files].slice(0, 20);
    for (let i = 0; i < list.length; i++) {
      setBusy(`Uploading ${i + 1} of ${list.length}…`);
      const f = list[i];
      try {
        if (VIDEO_TYPES.includes(f.type)) {
          if (f.size > MAX_MEDIA_BYTES) throw new Error(`${f.name} is over 5 MB. Trim it or send a shorter clip.`);
          await uploadRoomPhoto(db, b.property.id, room, f, f.type, pos++);
        } else {
          const blob = await resizeImage(f); await uploadRoomPhoto(db, b.property.id, room, blob, "image/jpeg", pos++);
        }
      }
      catch (e) { setErr(e instanceof Error ? e.message : "A file did not upload."); }
    }
    setBusy(""); await reload();
  }
  async function act(fn: () => Promise<unknown>) { setErr(""); try { await fn(); await reload(); } catch (e) { setErr(e instanceof Error ? e.message : "Could not do that."); } }

  return (
    <section className="stack gap-4">
      <h2>Photos and videos</h2>
      <p className="muted">At least {MIN_PHOTOS} real photos or short videos of each room: bedroom, bathroom, kitchen or sitting room, and the outside or gate. Daylight, lights on, no filters. Videos can be up to 5 MB each (MP4, MOV or WebM). The first photo is the cover on search results.</p>
      <div className="row wrap gap-2" role="tablist" aria-label="Room">
        {b.rooms.map((x) => { const n = b.photos.filter((p) => p.room_id === x.id).length; return <button key={x.id} type="button" role="tab" className="chip" aria-selected={room === x.id} onClick={() => setRoom(x.id)}>{x.name} · {n}/{MIN_PHOTOS}{n >= MIN_PHOTOS ? " ✓" : ""}</button>; })}
      </div>
      <div className="photo-grid">
        {photos.map((p: HostPhoto, i) => (
          <div key={p.id} className="photo-tile">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            {p.url && p.media_type === "video" ? <video src={`${p.url}#t=0.1`} aria-label={`${r?.name} video ${i + 1}`} muted playsInline preload="metadata" controls /> : p.url ? <img src={p.url} alt={`${r?.name} photo ${i + 1}`} loading="lazy" /> : null}
            {i === 0 ? <span className="badge cover">Cover</span> : null}
            <div className="tile-actions">
              {i > 0 ? <button type="button" className="btn btn-quiet btn-sm" onClick={() => act(() => setCoverPhoto(db, photos, p.id))}>Make cover</button> : <span />}
              <button type="button" className="icon-btn" aria-label={`Delete photo ${i + 1}`} onClick={() => act(() => deletePhoto(db, p))}><Icon name="trash-2" size={16} /></button>
            </div>
          </div>
        ))}
        <label className="dropzone">
          <input type="file" accept="image/jpeg,image/png,image/webp,video/mp4,video/quicktime,video/webm" multiple className="sr-only" onChange={(e) => { void add(e.target.files); e.target.value = ""; }} disabled={Boolean(busy)} />
          <span className="stack gap-2" style={{ alignItems: "center" }}><Icon name="upload" size={26} />{busy || "Add photos or videos"}<span className="caption">From your phone or computer · videos up to 5 MB</span></span>
        </label>
      </div>
      <p className={photos.length >= MIN_PHOTOS ? "small" : "notice"} style={photos.length >= MIN_PHOTOS ? { color: "var(--c-forest)", fontWeight: 600 } : undefined}>
        {photos.length >= MIN_PHOTOS ? `${r?.name} has enough photos and videos.` : `${r?.name}: ${photos.length} of ${MIN_PHOTOS}. Add ${MIN_PHOTOS - photos.length} more photos or videos.`}
      </p>
      {err ? <p className="alert" role="alert">{err}</p> : null}
      {onNext ? <button type="button" className="btn" style={{ alignSelf: "flex-end" }} onClick={onNext}>Continue <Icon name="chevron-right" size={18} /></button> : null}
    </section>
  );
}
