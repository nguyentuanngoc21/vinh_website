"use client";

import Link from "next/link";
import { useState } from "react";
import { CheckIcon, PlusIcon } from "@phosphor-icons/react/dist/ssr";

type AuthorBylineProps = {
  authorId: string;
  nickname: string;
  /** null = khách (chưa đăng nhập) — nút dẫn sang trang đăng nhập. */
  viewerId: string | null;
  initiallyFollowing: boolean;
  /** Đường dẫn quay lại sau khi đăng nhập. */
  loginNext: string;
};

/**
 * "bởi <tác giả>" ở trang truyện. Desktop: rê chuột (hoặc Tab tới) tên tác
 * giả hiện thẻ nhỏ có nút Theo dõi. Màn cảm ứng không có hover nên nút
 * Theo dõi nằm ngay cạnh tên. Gọi cùng API toggle với trình đọc
 * (POST /api/authors/:id/follow, xem reader.tsx).
 */
export function AuthorByline({ authorId, nickname, viewerId, initiallyFollowing, loginNext }: AuthorBylineProps) {
  const [following, setFollowing] = useState(initiallyFollowing);
  const [pending, setPending] = useState(false);
  const isSelf = viewerId === authorId;
  const profileHref = `/ket-noi?p=${authorId}`;

  const toggle = async () => {
    if (pending) return;
    setPending(true);
    const prev = following;
    setFollowing(!prev);
    try {
      const res = await fetch(`/api/authors/${authorId}/follow`, { method: "POST" });
      const data = await res.json().catch(() => null);
      setFollowing(res.ok && data ? !!data.following : prev);
    } catch {
      setFollowing(prev);
    } finally {
      setPending(false);
    }
  };

  const followButton = (className: string) =>
    viewerId ? (
      <button
        type="button"
        onClick={toggle}
        disabled={pending}
        aria-pressed={following}
        className={`inline-flex min-h-8 items-center justify-center gap-1 rounded-full px-3 text-[13px] font-semibold transition-colors disabled:opacity-60 ${
          following
            ? "border border-cream-border bg-surface text-brand-ink hover:border-brand-gold-dark"
            : "bg-brand-navy text-white hover:bg-brand-ink"
        } ${className}`}
      >
        {following ? <CheckIcon size={13} weight="bold" /> : <PlusIcon size={13} weight="bold" />}
        {following ? "Đang theo dõi" : "Theo dõi"}
      </button>
    ) : (
      <Link
        href={`/dang-nhap?next=${encodeURIComponent(loginNext)}`}
        className={`inline-flex min-h-8 items-center justify-center gap-1 rounded-full bg-brand-navy px-3 text-[13px] font-semibold text-white no-underline hover:bg-brand-ink ${className}`}
      >
        <PlusIcon size={13} weight="bold" /> Theo dõi
      </Link>
    );

  return (
    <div className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-stone-alt">
      <span>bởi</span>
      <span className="group relative inline-block">
        <Link href={profileHref} className="underline underline-offset-4 hover:text-brand-ink">
          {nickname}
        </Link>
        {!isSelf && (
          // Thẻ hover: chỉ trên thiết bị có chuột. pt-2 là "cầu" vô hình để rê
          // chuột từ tên xuống thẻ mà không bị đóng.
          <span className="invisible absolute left-0 top-full z-20 hidden pt-2 opacity-0 transition-opacity group-focus-within:visible group-focus-within:opacity-100 group-hover:visible group-hover:opacity-100 [@media(hover:hover)]:block">
            <span className="flex w-max items-center gap-3 rounded-xl border border-cream-border bg-surface px-3.5 py-3 shadow-[0_8px_24px_rgba(0,0,0,.12)]">
              <Link href={profileHref} className="text-[14px] font-semibold text-brand-ink no-underline hover:underline">
                {nickname}
              </Link>
              {followButton("")}
            </span>
          </span>
        )}
      </span>
      {!isSelf && followButton("[@media(hover:hover)]:hidden")}
    </div>
  );
}
