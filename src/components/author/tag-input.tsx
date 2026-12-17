"use client";

import { useEffect, useId, useMemo, useState } from "react";
import { Pill } from "@/components/ui";
import type { PopularTag } from "@/lib/search/popular-tags";

const MAX_TAGS = 20; // khớp CHECK books_tags_length_check (migrations/archive/20260824_add_book_tags_and_view_count.sql)
const MAX_SUGGESTIONS = 8;

type TagInputProps = {
  tags: string[];
  onChange: (tags: string[]) => void;
};

/** So khớp không phân biệt hoa/thường và dấu: "xuyen" khớp "Xuyên không". */
function fold(value: string): string {
  return value.normalize("NFD").replace(/\p{M}/gu, "").replace(/đ/gi, "d").toLowerCase().trim();
}

/**
 * Input thêm tag tự do — KHÁC GenreSelect (1 giá trị, danh sách cố định).
 * Gợi ý các tag nhiều truyện đang dùng (GET /api/books/popular-tags): ô
 * trống thì hiện tag phổ biến nhất, đang gõ thì hiện tag khớp. Chọn gợi ý
 * (hoặc gõ trùng một tag phổ biến) dùng đúng cách viết sẵn có, để link tag
 * ở trang truyện gom được nhiều truyện hơn.
 */
export function TagInput({ tags, onChange }: TagInputProps) {
  const [draft, setDraft] = useState("");
  const [popular, setPopular] = useState<PopularTag[]>([]);
  const [focused, setFocused] = useState(false);
  const [active, setActive] = useState(-1);
  const listId = useId();

  useEffect(() => {
    let cancelled = false;
    fetch("/api/books/popular-tags")
      .then((res) => (res.ok ? res.json() : null))
      .then((data) => {
        if (!cancelled && Array.isArray(data?.tags)) setPopular(data.tags);
      })
      .catch(() => {}); // gợi ý là phụ — lỗi thì vẫn nhập tay bình thường
    return () => {
      cancelled = true;
    };
  }, []);

  const suggestions = useMemo(() => {
    const taken = new Set(tags.map(fold));
    const query = fold(draft);
    return popular
      .filter((p) => !taken.has(fold(p.tag)) && (!query || fold(p.tag).includes(query)))
      .slice(0, MAX_SUGGESTIONS);
  }, [popular, tags, draft]);

  const full = tags.length >= MAX_TAGS;
  const showSuggestions = focused && !full && suggestions.length > 0;

  const add = (raw: string) => {
    const value = raw.trim();
    setDraft("");
    setActive(-1);
    if (!value || full) return;
    const canonical = popular.find((p) => fold(p.tag) === fold(value))?.tag ?? value;
    if (tags.some((t) => fold(t) === fold(canonical))) return;
    onChange([...tags, canonical]);
  };

  return (
    <div>
      <div className="mb-2 flex flex-wrap gap-2">
        {tags.map((tag) => (
          <Pill key={tag} onRemove={() => onChange(tags.filter((t) => t !== tag))}>
            {tag}
          </Pill>
        ))}
      </div>
      <input
        type="text"
        role="combobox"
        aria-expanded={showSuggestions}
        aria-controls={listId}
        aria-autocomplete="list"
        aria-activedescendant={showSuggestions && active >= 0 ? `${listId}-${active}` : undefined}
        value={draft}
        onChange={(e) => {
          setDraft(e.target.value);
          setActive(-1);
          setFocused(true); // mở lại gợi ý sau khi Escape
        }}
        onFocus={() => setFocused(true)}
        onKeyDown={(e) => {
          if (showSuggestions && (e.key === "ArrowDown" || e.key === "ArrowUp")) {
            e.preventDefault();
            // Vòng qua -1 (ô nhập, không chọn gợi ý nào) → 0..n-1 → -1.
            const step = e.key === "ArrowDown" ? 1 : -1;
            const n = suggestions.length;
            setActive((i) => (i + step < -1 ? n - 1 : i + step >= n ? -1 : i + step));
            return;
          }
          if (e.key === "Escape") {
            setActive(-1);
            setFocused(false);
            return;
          }
          if (e.key === "Enter" || e.key === ",") {
            e.preventDefault();
            add(showSuggestions && active >= 0 && active < suggestions.length ? suggestions[active].tag : draft);
          }
        }}
        onBlur={() => {
          setFocused(false);
          add(draft);
        }}
        disabled={full}
        placeholder={full ? `Tối đa ${MAX_TAGS} tag` : "Thêm tag, Enter để xác nhận"}
        className="w-full rounded-lg border border-cream-border bg-surface px-3 py-2.5 text-[13px] outline-none disabled:cursor-not-allowed disabled:opacity-60"
      />
      {showSuggestions && (
        <div className="mt-2">
          <p className="mb-1.5 text-[12px] text-stone-alt">{draft.trim() ? "Tag gợi ý" : "Tag phổ biến"}</p>
          <ul id={listId} role="listbox" aria-label="Tag gợi ý" className="flex flex-wrap gap-2">
            {suggestions.map((s, i) => (
              <li
                key={s.tag}
                id={`${listId}-${i}`}
                role="option"
                aria-selected={i === active}
                // mousedown (không phải click): chạy trước blur của input, nên
                // không bị onBlur thêm nhầm chữ đang gõ dở.
                onMouseDown={(e) => {
                  e.preventDefault();
                  add(s.tag);
                }}
                className={`inline-flex min-h-8 cursor-pointer items-center gap-1 rounded-full border px-3 py-1 text-[13px] transition-colors ${
                  i === active
                    ? "border-brand-navy bg-brand-navy text-white"
                    : "border-cream-border bg-surface text-ink hover:border-brand-gold-dark"
                }`}
              >
                #{s.tag}
                <span className={i === active ? "text-white/70" : "text-stone-alt"}>· {s.count}</span>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
