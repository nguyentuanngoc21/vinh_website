import { NextResponse } from "next/server";
import { getCachedPopularBookTags } from "@/lib/cache/public-data";

/**
 * GET /api/books/popular-tags — tag được nhiều truyện công khai dùng nhất,
 * cho gợi ý ở ô nhập tag của tác giả (src/components/author/tag-input.tsx).
 * Dữ liệu công khai, giống nhau với mọi người → cache chung 5 phút.
 */
export async function GET() {
  const tags = await getCachedPopularBookTags();
  return NextResponse.json({ tags }, { headers: { "Cache-Control": "public, max-age=300" } });
}
