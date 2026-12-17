import type { Metadata } from "next";
import { bookReferenceColumn } from "@/lib/story/book-reference";
import Link from "next/link";
import { lora } from "@/lib/fonts";
import { notFound } from "next/navigation";
import { after } from "next/server";
import { cache } from "react";
import { EyeIcon, StarIcon, StackIcon } from "@phosphor-icons/react/dist/ssr";
import { SiteHeader } from "@/components/site-header";
import { SiteFooter } from "@/components/site-footer";
import { BookCover } from "@/components/covers/book-cover";
import { AuthorByline } from "@/components/story/author-byline";
import { GENRE_SLUGS } from "@/lib/covers/genre-styles";
import { StoryCtaButtons } from "@/components/story/story-cta-buttons";
import { StoryTabs } from "@/components/story/story-tabs";
import { StoryContestCards } from "@/components/contests/story-contest-cards";
import { ExclusiveBadge } from "@/components/story/exclusive-badge";
import { ReadingSourceMarker } from "@/components/reading/reading-source-marker";
import { readingSourceFromParam } from "@/lib/reading/reading-source";
import { getStoryContestCards } from "@/lib/contests/public-view";
import { computeBookStatus } from "@/lib/story/status";
import { ReportContentButton } from "@/components/story/report-content-button";
import { resolveBookCoverUrl } from "@/lib/covers/resolve-book-cover";
import { createClient, createServiceRoleClient } from "@/lib/supabase/server";
import { getAuthedViewer } from "@/lib/wallet/session";
import { resolveAgeGate } from "@/lib/age-rating-access";
import { Age16Confirm, Age18Notice, AgeRatingBadge, ContentWarningList } from "@/components/story/age-gate";
import { RewardEngine } from "@/lib/quests/reward-engine";
import { loadPinnedChapterComments } from "@/lib/reading/pinned-comments";


// Query sách dùng chung cho generateMetadata và page — cache() dedupe
// trong cùng 1 request nên chỉ chạy 1 lần. Trả row thô (kể cả chưa
// publish): metadata vẫn dùng như cũ, page tự kiểm `published` để 404.
const getBookBySlug = cache(async (slug: string) => {
  const supabase = await createClient();
  const { data } = await supabase
    .from("books")
    .select(
      "id, slug, title, synopsis, genre, tags, view_count, author_id, cover_design_item_id, published, is_exclusive, age_rating, content_warnings"
    )
    .eq(bookReferenceColumn(slug), slug)
    .maybeSingle();
  return data;
});

export async function generateMetadata({ params }: PageProps<"/truyen/[slug]">): Promise<Metadata> {
  const { slug } = await params;
  const book = await getBookBySlug(slug);

  return {
    title: book ? `${book.title} — Vịnh` : "Truyện — Vịnh",
    // Truyện 18+: không đưa tóm tắt vào thẻ meta (trang cũng ẩn nó với người chưa xác thực tuổi).
    description: book && book.age_rating !== "18" ? (book.synopsis ?? undefined) : undefined,
    // Xem giải thích đầy đủ ở generateMetadata của
    // src/app/read/[bookSlug]/[chapterId]/page.tsx — cùng lý do áp dụng
    // cho trang giới thiệu truyện (có tóm tắt là text công khai).
    other: { robots: "noai, noimageai" },
  };
}

export default async function StoryPage({
  params,
  searchParams,
}: PageProps<"/truyen/[slug]"> & { searchParams: Promise<{ from?: string }> }) {
  const { slug } = await params;
  const { from } = await searchParams;
  // Nguồn truy cập cho phiên đọc (analytics) — xem src/lib/reading/reading-source.ts.
  const readingSource = readingSourceFromParam(from);
  const supabase = await createClient();
  const serviceClient = createServiceRoleClient();

  const book = await getBookBySlug(slug);

  // Trang này luôn public-only — 404 cả với chính tác giả nếu chưa
  // publish. Tác giả xem/soạn truyện qua /author, không qua route này.
  if (!book || !book.published) notFound();

  const [viewer, { data: authorProfile }, { data: chapters }] = await Promise.all([
    // getAuthedUserId() thử cả session cookie tự ký VÀ Supabase Auth thật
    // (src/lib/wallet/session.ts) — nhất quán với các route khác trong
    // repo (penalty, wallet), thay vì chỉ supabase.auth.getUser() (bỏ lọt
    // trường hợp chỉ có session cookie tự ký).
    getAuthedViewer(serviceClient),
    supabase.from("author_public_profiles").select("nickname").eq("id", book.author_id).maybeSingle(),
    // Service-role: RLS chapters ẩn chương truyện 18+ với người chưa xác thực
    // tuổi (kể cả người đã xác thực nhưng chỉ có cookie phiên tự ký). Chỉ lấy
    // tiêu đề/mốc thời gian, không lấy nội dung; danh sách này bị ẩn khỏi
    // trang khi cổng 18+ đóng (xem ageGate bên dưới).
    serviceClient
      .from("chapters")
      .select("id, title, order_index, created_at, published_at, is_last_chapter")
      .eq("book_id", book.id)
      .eq("published", true)
      .order("order_index", { ascending: true }),
  ]);
  const viewerId = viewer?.id ?? null;
  // Cổng độ tuổi — xem src/lib/age-rating-access.ts. verify18: làm mờ bìa,
  // ẩn tóm tắt + mục lục + nút đọc, thay bằng lời nhắc xác thực.
  const ageGate = await resolveAgeGate(serviceClient, book, viewer);
  const age18Blocked = ageGate.gate === "verify18";

  // Nhiệm vụ reader_view_recommendations — chỉ khi đến từ mục "Gợi ý cho
  // bạn" ở trang chủ (?from=goi-y, xem recommended-for-you.tsx), không
  // tính lượt xem thường. Best-effort, kết quả không hiển thị trên trang
  // → chạy trong after() (sau khi response đã trả), không cộng latency.
  // Callback chỉ gọi RPC qua serviceClient, không đụng cookies()/headers().
  if (viewerId && from === "goi-y") {
    after(async () => {
      const result = await RewardEngine.incrementTaskProgress(serviceClient, {
        userId: viewerId,
        taskCode: "reader_view_recommendations",
      });
      if (!result.ok) console.error("[truyen/slug] incrementTaskProgress failed:", result.error);
    });
  }

  const publishedChapters = chapters ?? [];
  const chapterIds = publishedChapters.map((c) => c.id);

  // Các query dưới đây chỉ phụ thuộc book/viewerId/chapterIds, không phụ
  // thuộc lẫn nhau — chạy song song.
  const [contestCards, coverUrl, { data: voteRows }, { data: progress }, characters, pinnedByChapter, { data: authorFollow }] = await Promise.all([
    // Contest card (dự thi / đạt giải) — suy ra từ contest_submissions /
    // contest_awards, không lưu cờ trên books. Lỗi ở đây không làm hỏng trang truyện.
    getStoryContestCards(serviceClient, { bookId: book.id, viewerId }).catch((error) => {
      console.error("[truyen/slug] contest cards failed:", error);
      return [];
    }),
    resolveBookCoverUrl(supabase, book),
    chapterIds.length
      ? supabase.from("chapter_vote_counts").select("chapter_id, vote_count").in("chapter_id", chapterIds)
      : Promise.resolve({ data: [] as { chapter_id: string; vote_count: number }[] }),
    // "Tiếp tục đọc" — xem kiểm tra continueChapterId bên dưới.
    viewerId
      ? serviceClient.from("book_progress").select("chapter_id").eq("book_id", book.id).eq("user_id", viewerId).maybeSingle()
      : Promise.resolve({ data: null }),
    loadCharacters(supabase, serviceClient, book.id, viewerId),
    // Bình luận tác giả ghim mỗi chương — hiện khi hover chương ở tab "Chương".
    loadPinnedChapterComments(serviceClient, chapterIds),
    // Trạng thái nút "Theo dõi" ở dòng tác giả (AuthorByline).
    viewerId && viewerId !== book.author_id
      ? serviceClient.from("author_follows").select("author_id").eq("author_id", book.author_id).eq("follower_id", viewerId).maybeSingle()
      : Promise.resolve({ data: null }),
  ]);

  const firstChapter = publishedChapters[0] ?? null;
  const lastChapter = publishedChapters.at(-1) ?? null;

  const latestCreatedAt = publishedChapters.length
    ? publishedChapters.reduce((max, c) => {
        const publishedAt = c.published_at ?? c.created_at;
        return publishedAt > max ? publishedAt : max;
      }, publishedChapters[0].published_at ?? publishedChapters[0].created_at)
    : null;

  const status = computeBookStatus({
    hasPublishedLastChapter: publishedChapters.some((c) => c.is_last_chapter),
    latestPublishedChapterCreatedAt: latestCreatedAt,
  });

  const voteByChapter = new Map((voteRows ?? []).map((r) => [r.chapter_id, r.vote_count]));
  const totalVoteCount = (voteRows ?? []).reduce((sum, r) => sum + r.vote_count, 0);

  // "Tiếp tục đọc" — chỉ hiện nếu chương đã đọc còn nằm trong danh sách
  // chương published hiện tại (phòng trường hợp tác giả gỡ publish sau đó).
  const continueChapterId: string | null =
    progress?.chapter_id && chapterIds.includes(progress.chapter_id) ? progress.chapter_id : null;

  const chaptersAscending = publishedChapters.map((c) => ({
    id: c.id,
    title: c.title,
    createdAt: c.published_at ?? c.created_at,
    voteCount: voteByChapter.get(c.id) ?? 0,
    pinnedComment: pinnedByChapter.get(c.id) ?? null,
  }));

  return (
    <div className={`${lora.variable} flex-1 bg-surface-muted`}>
      <div className="mx-auto max-w-[1280px] bg-surface">
        <SiteHeader sticky={false} />
        {ageGate.gate === "confirm16" && <Age16Confirm />}
        <main className="px-4 py-6 sm:px-8 sm:py-9 lg:px-11">
          <div className="flex flex-col gap-6 sm:flex-row sm:gap-8">
            <div className="mx-auto w-[156px] shrink-0 sm:mx-0 sm:w-[200px]">
              <div className="relative aspect-[2/3] overflow-hidden rounded-[14px] shadow-[0_8px_24px_rgba(0,0,0,.12)]">
                <BookCover
                  id={book.id}
                  title={book.title}
                  author={authorProfile?.nickname}
                  genre={book.genre}
                  coverUrl={coverUrl}
                  className={`h-full w-full ${age18Blocked ? "scale-110 blur-xl" : ""}`}
                />
                {age18Blocked && (
                  <div className="absolute inset-0 flex items-center justify-center bg-brand-navy/30">
                    <AgeRatingBadge rating="18" className="px-4 py-1.5 text-[18px]" />
                  </div>
                )}
              </div>
            </div>

            <div className="flex min-w-0 flex-1 flex-col">
              <h1 className="font-[family-name:var(--font-lora)] text-2xl font-bold leading-tight text-brand-ink sm:text-[28px]">
                {book.title}
              </h1>
              {authorProfile?.nickname && (
                <AuthorByline
                  authorId={book.author_id}
                  nickname={authorProfile.nickname}
                  viewerId={viewerId}
                  initiallyFollowing={!!authorFollow}
                  loginNext={`/truyen/${book.id}`}
                />
              )}
              {(book.is_exclusive || book.age_rating !== "all") && (
                <div className="mt-2.5 flex flex-wrap items-center gap-2">
                  <AgeRatingBadge rating={book.age_rating} />
                  {book.is_exclusive && <ExclusiveBadge />}
                </div>
              )}
              <ContentWarningList warnings={book.content_warnings} />

              <div className="mt-3.5 flex flex-wrap items-center gap-3.5 text-sm text-stone-alt sm:gap-5">
                <span className="flex items-center gap-1.5">
                  <EyeIcon size={17} /> {book.view_count.toLocaleString("vi-VN")}
                </span>
                <span className="flex items-center gap-1.5">
                  <StarIcon size={17} weight="fill" className="text-brand-gold-dark" /> {totalVoteCount.toLocaleString("vi-VN")}
                </span>
                <span className="flex items-center gap-1.5">
                  <StackIcon size={17} /> {publishedChapters.length} chương
                </span>
              </div>

              <div className="mt-5">
                {ageGate.gate === "verify18" ? (
                  <Age18Notice reason={ageGate.reason} nextPath={`/truyen/${book.id}`} />
                ) : (
                  <StoryCtaButtons
                    bookSlug={book.id}
                    firstChapterId={firstChapter?.id ?? null}
                    lastChapterId={lastChapter?.id ?? null}
                    continueChapterId={continueChapterId}
                  />
                )}
              </div>

              <StoryContestCards cards={contestCards} />
              {readingSource && <ReadingSourceMarker bookId={book.id} source={readingSource} />}
              <ReportContentButton bookId={book.id} />

              {(book.genre || book.tags.length > 0) && (
                <div className="mt-4 flex flex-wrap gap-2">
                  {book.genre && (
                    <Link
                      href={`/truyen?the-loai=${GENRE_SLUGS[book.genre]}`}
                      className="inline-flex min-h-8 items-center rounded-full bg-brand-navy px-[13px] py-1.5 text-[13px] font-semibold text-white no-underline transition-colors hover:bg-brand-ink"
                    >
                      {book.genre}
                    </Link>
                  )}
                  {book.tags.map((tag) => (
                    <Link
                      key={tag}
                      href={`/truyen?tag=${encodeURIComponent(tag)}`}
                      className="inline-flex min-h-8 items-center rounded-full bg-neutral-bg px-[13px] py-1.5 text-[13px] font-medium text-ink no-underline transition-colors hover:text-brand-gold-dark"
                    >
                      #{tag}
                    </Link>
                  ))}
                </div>
              )}

              {age18Blocked ? (
                <p className="mt-4 text-[14.5px] italic text-stone-light">Tóm tắt được ẩn với nội dung 18+.</p>
              ) : book.synopsis ? (
                <p className="mt-4 max-w-[900px] whitespace-pre-line text-[14.5px] leading-[1.7] text-ink">{book.synopsis}</p>
              ) : (
                <p className="mt-4 text-[14.5px] italic text-stone-light">Truyện này chưa có mô tả</p>
              )}
            </div>
          </div>

          {!age18Blocked && (
            <div className="mt-8 max-w-[900px] sm:mt-10">
              <StoryTabs
                bookSlug={book.id}
                status={status}
                lastUpdatedLabel={latestCreatedAt ? new Date(latestCreatedAt).toLocaleDateString("vi-VN") : null}
                genre={book.genre}
                chaptersAscending={chaptersAscending}
                characters={characters}
              />
            </div>
          )}
        </main>
        <SiteFooter />
      </div>
    </div>
  );
}

// Nhân vật của truyện + cờ "đang theo dõi" của viewer. 2 bước nối tiếp
// (character_follows cần id nhân vật), gói trong 1 promise để chạy song
// song với các query khác của trang.
async function loadCharacters(
  supabase: Awaited<ReturnType<typeof createClient>>,
  serviceClient: ReturnType<typeof createServiceRoleClient>,
  bookId: string,
  viewerId: string | null
) {
  const { data: characterRows } = await supabase
    .from("public_characters")
    .select("id, name, role, trope, story_role, aliases, avatar_url, description")
    .eq("book_id", bookId)
    .order("created_at", { ascending: true });
  const characterIds = (characterRows ?? []).map((c) => c.id);
  const { data: myFollowRows } =
    viewerId && characterIds.length
      ? await serviceClient.from("character_follows").select("character_id").eq("follower_id", viewerId).in("character_id", characterIds)
      : { data: [] as { character_id: string }[] };
  const followedCharacterIds = new Set((myFollowRows ?? []).map((r) => r.character_id));
  return (characterRows ?? []).map((c) => ({
    id: c.id,
    name: c.name,
    role: c.role,
    trope: c.trope,
    story_role: c.story_role, aliases: c.aliases, avatar_url: c.avatar_url, description: c.description,
    followedByViewer: followedCharacterIds.has(c.id),
  }));
}
