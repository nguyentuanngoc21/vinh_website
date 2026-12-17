import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/types";

export type PopularTag = { tag: string; count: number };

const MAX_TAGS = 200;

/**
 * Đếm số truyện dùng mỗi tag, nhiều nhất trước. Tag khác hoa/thường
 * ("Ma vương" / "ma vương") gộp chung, giữ cách viết được dùng nhiều nhất
 * làm tên hiển thị — gợi ý sẽ đẩy tác giả về cùng một cách viết.
 */
export function countTags(rows: { tags: string[] }[]): PopularTag[] {
  const byKey = new Map<string, { count: number; spellings: Map<string, number> }>();
  for (const { tags } of rows) {
    for (const tag of new Set(tags)) {
      const key = tag.toLocaleLowerCase("vi");
      const entry = byKey.get(key) ?? { count: 0, spellings: new Map() };
      entry.count += 1;
      entry.spellings.set(tag, (entry.spellings.get(tag) ?? 0) + 1);
      byKey.set(key, entry);
    }
  }
  return [...byKey.values()]
    .map(({ count, spellings }) => ({
      tag: [...spellings].sort((a, b) => b[1] - a[1])[0][0],
      count,
    }))
    .sort((a, b) => b.count - a.count || a.tag.localeCompare(b.tag, "vi"))
    .slice(0, MAX_TAGS);
}

export async function getPopularBookTags(supabase: SupabaseClient<Database>): Promise<PopularTag[]> {
  // shortcut: đếm trong JS trên tối đa 1000 truyện nhiều lượt xem nhất (giới hạn mặc định của PostgREST);
  // khi số truyện công khai vượt ~1000, chuyển sang 1 RPC SQL unnest(tags) + group by.
  const { data, error } = await supabase
    .from("books")
    .select("tags")
    .eq("published", true)
    .is("deleted_at", null)
    .order("view_count", { ascending: false })
    .limit(1000);
  if (error) {
    console.error("[popular-tags] query failed:", error);
    return [];
  }
  return countTags(data ?? []);
}
