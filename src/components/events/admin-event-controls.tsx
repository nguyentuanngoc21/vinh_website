"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { EVENT_GAME_DEFINITIONS } from "@/lib/events/game-definitions";
export function AdminEventControls({ id, hidden, gameIds, archived = false }: { id: string; hidden: boolean; gameIds: string[]; archived?: boolean }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState(gameIds.filter(id => EVENT_GAME_DEFINITIONS.some(game => game.id === id)));
  async function save(body: { hidden?: boolean; gameIds?: string[]; archived?: boolean }) {
    setPending(true); setError(null);
    try {
      const response = await fetch(`/api/admin/events/${id}`, { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Không lưu được thay đổi.");
      if (body.archived === false) setSelected([]);
      router.refresh();
    } catch (error) { setError(error instanceof Error ? error.message : "Kết nối bị gián đoạn."); }
    finally { setPending(false); }
  }
  return <div className="mt-5 space-y-4 border-t border-line pt-5">
    <div className="flex flex-wrap gap-3">
      <button disabled={pending} onClick={() => void save({ hidden: !hidden })} className="rounded-full border border-line bg-surface px-4 py-2 text-sm font-bold text-brand-ink disabled:opacity-50">{hidden ? "Hiện lại sự kiện" : "Ẩn sự kiện"}</button>
      <button disabled={pending} onClick={() => void save({ archived: !archived })} className="rounded-full border border-line px-4 py-2 text-sm font-bold disabled:opacity-50">{archived ? "Khôi phục sự kiện" : "Lưu trữ sự kiện"}</button>
    </div>
    <p className="text-xs text-stone">{archived ? "Đã lưu trữ. Khôi phục sẽ bỏ chọn trò chơi; kiểm tra dịch vụ trước khi gắn lại." : "Lưu trữ giữ trang sự kiện và khóa cấp vé mới. Các phiên game đã mở cần được kết thúc tại dịch vụ game."}</p>
    <fieldset disabled={pending || archived} className="space-y-3">
      <legend className="mb-3 text-sm font-bold">Trò chơi của sự kiện</legend>
      {EVENT_GAME_DEFINITIONS.map(game => <label key={game.id} className="flex gap-2 text-sm"><input type="checkbox" checked={selected.includes(game.id)} onChange={event => setSelected(event.target.checked ? [...selected, game.id] : selected.filter(id => id !== game.id))} />{game.title}</label>)}
      <button type="button" onClick={() => void save({ gameIds: selected })} className="rounded-full bg-brand-gold px-4 py-2 text-sm font-bold text-brand-navy">Lưu trò chơi</button>
    </fieldset>
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
  </div>;
}
