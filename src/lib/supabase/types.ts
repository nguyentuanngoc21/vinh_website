export type TreasurySnapshotRow = {
  id: string; balance_vnd: number; fee_buffer_vnd: number; as_of: string;
  note: string; created_by: string; created_at: string;
};
export type TreasuryBankEntryRow = {
  id: string; source: string; external_id: string; direction: "in" | "out";
  amount_vnd: number; fee_vnd: number; occurred_at: string;
  reference_type: "deposit" | "withdrawal" | null; reference_id: string | null;
  created_by: string; created_at: string;
};
export type TreasuryLinkRow = {
  id: number; bank_entry_id: string; reference_type: "deposit" | "withdrawal" | null;
  reference_id: string | null; note: string; created_by: string; created_at: string;
};
/**
 * Hand-written to match docs/supabase/schema.sql for now. Once the
 * Supabase project exists, replace this file with the generated version:
 *
 *   npx supabase gen types typescript --project-id <ref> > src/lib/supabase/types.ts
 *
 * Keeping it hand-written until then means `createClient<Database>()`
 * gives real autocomplete/type-checking on `.from("profiles")` etc. instead
 * of `any`, without requiring a live project during early development.
 */

export type Role = "user" | "admin" | "super_admin";
export type ManuscriptImportJob = {
  id: string; owner_id: string; status: "uploading" | "queued" | "processing" | "succeeded" | "failed";
  input_path: string; output_path: string | null; attempts: number; lease_token: string | null;
  lease_until: string | null; available_at: string; expires_at: string; error_message: string | null; created_at: string;
};
export type CommunityEventRow = {
  archived_at: string | null; archived_by: string | null;
  id: string; organizer_id: string; title: string; summary: string; overview: string;
  starts_at: string; ends_at: string; venue: string; address: string; city: string;
  price_vnd: number | null; ticket_url: string | null; banner_path: string | null; google_maps_url: string | null;
  category: string; organizer_bio: string; travel_notes: Record<string, string>;
  games: { id: string; title: string; description: string }[];
  status: "draft" | "published"; hidden: boolean; created_at: string; updated_at: string;
};
export type CreatorTag =
  | "author"
  | "illustrator"
  | "narrator"
  // Added by migrations/archive/20260901_add_blogger_creator_tag.sql — chỉ là nhãn
  // lọc ở Kết nối, KHÔNG kéo theo mục "Blog" trong danh sách tác phẩm (repo
  // chưa có bảng blog_posts thật, xem ghi chú đầu docs/supabase/schema.sql).
  | "blogger";

export type ContentSource = "independent" | "story_upload";

// Xem migrations/archive/20260901_add_design_item_gallery_metadata.sql +
// migrations/archive/20260919_add_design_albums_and_multi_upload.sql (mở rộng 4 →
// 14, additive — không remap giá trị cũ). 10 giá trị mới khớp cột "Loại
// sản phẩm" của mega-menu (nav-strip-links.tsx) — xem
// src/lib/design/get-design-gallery.ts (DESIGN_CATEGORIES).
export type DesignItemCategory =
  | "bia_truyen"
  | "nhan_vat_don"
  | "nhan_vat_nhom"
  | "vu_khi_trang_bi"
  | "boi_canh_phong_canh"
  | "linh_vat"
  | "trang_phuc"
  | "chibi_deform"
  | "emote_pack"
  | "logo_icon"
  | "fan_art"
  | "tranh_doi"
  | "minh_hoa"
  | "poster_audio";

// Xem migrations/archive/20260919_add_design_albums_and_multi_upload.sql +
// src/lib/design/art-styles.ts. Dùng cho design_albums.art_style — khớp
// cột "Phong cách nghệ thuật" của mega-menu.
export type ArtStyle =
  | "anime_manga"
  | "ban_ta_thuc"
  | "ta_thuc"
  | "chibi"
  | "flat_vector"
  | "co_trang"
  | "dark_fantasy"
  | "pixel_art"
  | "painterly"
  | "render_3d";

// Dùng bởi hệ thống sinh bìa tự động (src/lib/covers/genre-styles.ts) khi
// books.cover_design_item_id còn null. 10 giá trị = taxonomy CHÍNH THỨC
// của nền tảng (migrations/archive/20260825_update_book_genres.sql, thay cho 8
// giá trị tạm ban đầu ở migrations/archive/20260819_add_book_genre.sql). Cột
// thật là `text` + CHECK, không phải Postgres enum, nên type ở đây là
// union thường, không map từ 1 Postgres enum type.
export type BookGenre =
  | "Linh dị"
  | "Cổ tích & Thần thoại"
  | "Dã sử"
  | "Trinh thám"
  | "Tâm lý - tội phạm"
  | "Tình cảm"
  | "Đời sống - Xã hội"
  | "Khoa học viễn tưởng"
  | "Tiên hiệp/ kiếm hiệp"
  | "Kỳ ảo";

// achievement_templates.metric — NULL = không tự tính (thành tựu
// streak-linked qua streak_milestones.badge_id). 6 giá trị đầu từ
// migrations/archive/20260908_add_achievements.sql (3 role) +
// migrations/archive/20260917_add_reading_event_log.sql (3 giá trị dựa
// reading_history). 9 giá trị sau từ
// migrations/archive/20260919_add_reading_behavior_achievements.sql — mỗi giá trị
// 1 công thức riêng, tính song song ở sync_user_achievements() (SQL,
// nguồn sự thật cho unlock) và getMetricCounts() (TS,
// src/lib/quests/achievement-service.ts, chỉ để vẽ progress bar) — PHẢI
// khớp nhau, sửa 1 bên nhớ sửa bên kia.
export type AchievementMetric =
  | "books_published"
  | "audio_published"
  | "design_published"
  | "chapters_read"
  | "genres_read_count"
  | "night_reads_count"
  | "finished_stories_count"
  | "longest_consecutive_chapters"
  | "distinct_reading_days_count"
  | "max_reading_sessions_per_day"
  | "max_gap_days_same_book"
  | "weekend_both_days_read"
  | "max_books_read_same_genre"
  | "max_genres_within_15_days"
  | "topup_count"
  | "sad_ending_finished_count"
  | "underrated_finished_count"
  | "bookmarked_books_count"
  | "max_bookmarked_books_same_genre"
  | "saved_highlights_count"
  | "villain_followed_count"
  | "hero_followed_count"
  | "character_guardian_achieved";

// characters.role — phân loại rộng, KHÁC characters.trope (free-text, tác
// giả tự gõ). Xem migrations/archive/20260919_add_characters.sql.
export type CharacterRole = "hero" | "villain" | "neutral";
/** Cách nhân vật xuất hiện ở truyện KHÁC của cùng tác giả (character_book_links). */
export type CharacterBookAppearance = "main" | "cameo" | "dismissed";
export type StoryTermKind = "place" | "item" | "skill" | "organization" | "other";
export type StoryTerm = {
  id: string; kind: StoryTermKind; name: string; aliases: string | null; description: string | null; pinned: boolean;
};
export type CharacterProfile = {
  id: string; name: string; role: CharacterRole; trope: string | null;
  archived_at: string | null; is_public: boolean; show_role: boolean;
  story_role: "main" | "supporting" | "cameo"; aliases: string | null; avatar_url: string | null;
  description: string | null; private_notes: string | null; created_at: string;
};

export type TransactionType =
  | "signup_bonus"
  | "daily_task_reward"
  | "purchase_chapter"
  | "topup"
  | "refund"
  | "admin_adjustment"
  | "screenshot_penalty"
  // Added by migrations/archive/20260807_wallet_ledger_extension.sql.
  | "purchase_credit" // author's revenue-share leg of a purchase_chapter debit — starts 'pending'
  | "withdrawal"
  | "platform_bonus"
  // Added by migrations/archive/20260827_add_quest_reward_transaction_type.sql —
  // reference_type = 'quest', reference_id = task_templates.id or
  // hidden_quests.id. No separate quest ledger; reuses apply_transaction().
  | "quest_reward"
  // Added by migrations/archive/20260827_add_streak_bonus_transaction_type.sql —
  // reference_type = 'streak_milestone', reference_id = streak_milestones.id.
  // Deliberately separate from 'quest_reward' — not tied to any quest,
  // never a multiplier on task_templates/hidden_quests rewards.
  | "streak_bonus"
  // Added by migrations/archive/20260827_add_streak_rescue_transaction_type.sql —
  // a DEBIT (negative amount), reference_type = 'streak_rescue'. Paid by
  // the user to save a streak after missing exactly 1 day with an empty
  // rest-day bank. Separate from 'streak_bonus' (a credit) for the same
  // reason purchase_chapter/purchase_credit are separate.
  | "streak_rescue"
  // Hệ thống giao dịch commission (schema.sql phần 12) — xem
  // migrations/archive/20260901_add_order_payment_transaction_type.sql,
  // 20260901_add_order_earning_transaction_type.sql. 'order_payment' = vế
  // trừ ngay-lập-tức của buyer (status luôn 'completed', KHÔNG 'pending').
  // 'order_earning' = vế cộng (pending, hold period) của seller, ghi tại
  // buyer_confirmed/auto_confirmed — KHÔNG ghi lúc đặt cọc.
  | "order_payment"
  | "order_earning"
  // Hoàn tiền khi hủy Order (Mục 5.1) — cộng ngay, không hold period. Thêm
  // bởi migrations/archive/20260901_add_order_refund_transaction_type.sql.
  | "order_refund"
  // Thưởng thành tựu (author/narrator/designer) — reference_type =
  // 'achievement', reference_id = achievement_templates.id. Only written
  // when achievement_templates.reward_tokens > 0. Added by
  // migrations/archive/20260908_add_achievement_bonus_transaction_type.sql.
  | "achievement_bonus";

// schema.sql phần 12. Giữ đủ 8 giá trị đúng sơ đồ đặc tả dù
// 'brief_confirmed'/'deposit_paid' chỉ dừng lại rất ngắn trong thực tế —
// xem record_order_payment() trong migrations/archive/20260901_add_order_system_core.sql.
export type OrderStatus =
  | "draft"
  | "brief_confirmed"
  | "deposit_paid"
  | "in_progress"
  | "delivered"
  | "completed"
  | "cancelled"
  | "disputed";

export type ServiceType = "illustration" | "voice" | "ghostwriting";

// Quest System taxonomy — see migrations/archive/20260827_extend_task_templates_for_quests.sql.
// Same 6 values used by task_templates.quest_type and quest_examples_pool.quest_type.
export type QuestType = "discovery" | "engagement" | "lore_hunt" | "cross_compare" | "prediction" | "topup";

// task_templates.for_role — gate theo sản phẩm THẬT đã đăng (books/
// audio_narrations/design_items), tính bằng EXISTS (src/lib/quests/
// creator-roles.ts), KHÔNG phải profiles.creator_tags. Không có "reader" —
// đó là mặc định khi for_role NULL. See
// migrations/archive/20260908_add_task_template_role_gating.sql.
export type CreatorRole = "author" | "narrator" | "designer";

// Polymorphic discriminator for quest_id columns (quest_reset_events,
// anchored_comments) — disambiguates task_templates.id vs hidden_quests.id.
// No FK, same pattern as purchase_transactions.chapter_id.
export type QuestSource = "task_template" | "hidden_quest";

// See migrations/archive/20260807_wallet_ledger_extension.sql part 2. Every row
// created before that migration is 'completed' by default (backfilled).
export type TransactionStatus = "pending" | "processing" | "available" | "completed" | "failed" | "reversed";

// Nguồn truy cập của phiên đọc — chỉ cho analytics, không vào điểm cuộc thi
// (client tự khai được). Xem migrations/archive/20260926_add_reading_session_tracking.sql.
export type ReadingSource = "contest" | "trending" | "search" | "profile" | "recommendation" | "other";

export type DepositStatus = "pending" | "success" | "failed";
export type WithdrawalStatus = "pending" | "processing" | "success" | "failed";

// Contest Engine — xem migrations/archive/20260926_add_contest_engine_core.sql và
// docs/CONTEST_ENGINE_AUDIT_AND_PLAN.md (ma trận trạng thái ở mục IV.4, VI.1).
export type ContestStatus =
  | "draft"
  | "announced"
  | "submission_open"
  | "submission_closed"
  | "community_voting"
  | "judging"
  | "results"
  | "archived";
export type ContestSubmissionStatus =
  | "submitted"
  | "eligible"
  | "ineligible"
  | "withdrawn"
  | "disqualified"
  | "shortlisted";

// Một phần tử của contest_submissions.review_flags (Q2 "Cần bổ sung" — mục
// XIX.6 của tài liệu thiết kế). "Cần bổ sung" = còn cờ visible_to_author
// chưa resolved_at.
// Tín hiệu gian lận (P10): chỉ "confirmed" mới loại phiếu/độc giả khỏi điểm.
export type ContestFraudSeverity = "low" | "medium" | "high";
export type ContestFraudStatus = "open" | "confirmed" | "dismissed";

// Phiếu chấm của giám khảo (Slice 2.5b).
export type JudgeScorecardStatus = "draft" | "finalized" | "invalidated";

// Nhiệm vụ sự kiện cuộc thi (Slice 3.1).
export type ContestQuestAction = "read_entry_chapter" | "read_hidden_gem" | "comment_entry" | "save_entry" | "vote_entry";
export type ContestActivityEvent = "chapter_completed" | "comment" | "reading_list_add" | "vote";

export type ContestReviewFlag = {
  id: string;
  code: string;
  source: "system" | "admin";
  message: string;
  visible_to_author: boolean;
  fix_by: string | null;
  created_at: string;
  created_by: string | null;
  resolved_at: string | null;
  resolved_by: string | null;
  resolution: "fixed" | "dismissed" | "escalated" | null;
};

export type Database = {
  public: {
    Tables: {
      treasury_snapshots: {
        Row: TreasurySnapshotRow;
        Insert: Omit<TreasurySnapshotRow, "created_at">;
        Update: never; Relationships: [];
      };
      treasury_bank_entries: {
        Row: TreasuryBankEntryRow;
        Insert: Omit<TreasuryBankEntryRow, "id" | "created_at">;
        Update: never; Relationships: [];
      };
      treasury_reconciliation_links: {
        Row: TreasuryLinkRow;
        Insert: Omit<TreasuryLinkRow, "id" | "created_at">;
        Update: never; Relationships: [];
      };
      manuscript_import_jobs: {
        Row: ManuscriptImportJob;
        Insert: never;
        Update: Partial<Pick<ManuscriptImportJob, "status" | "error_message">>;
        Relationships: [];
      };
      community_events: {
        Row: CommunityEventRow;
        Insert: Omit<CommunityEventRow, "created_at" | "updated_at" | "games" | "hidden" | "organizer_bio" | "archived_at" | "archived_by"> & { games?: CommunityEventRow["games"]; hidden?: boolean; organizer_bio?: string };
        Update: Partial<Omit<CommunityEventRow, "id" | "organizer_id" | "created_at">>;
        Relationships: [];
      };
      // Khai báo tại chỗ (không import từ src/lib/moderation) — file này dùng
      // chung với mobile-vinh, nơi alias "@/..." không phân giải được.
      // Khớp ContentReport ở src/lib/moderation/content-reports.ts.
      content_reports: {
        Row: {
          id: string; reporter_id: string; book_id: string; chapter_id: string | null;
          reason: "offensive" | "age_rating" | "plagiarism"; description: string; evidence_url: string | null;
          book_title: string; chapter_title: string | null; book_slug: string;
          status: "pending" | "reviewing" | "resolved" | "dismissed";
          resolution_note: string | null; reviewed_by: string | null;
          created_at: string; updated_at: string;
        };
        Insert: Pick<Database["public"]["Tables"]["content_reports"]["Row"],
          "reporter_id" | "book_id" | "chapter_id" | "reason" | "description" | "evidence_url" | "book_title" | "chapter_title" | "book_slug">;
        Update: Partial<Database["public"]["Tables"]["content_reports"]["Row"]>;
        Relationships: [];
      };
      chapter_publication_schedules: {
        Row: { id: string; book_id: string; author_id: string; chapter_ids: string[]; starts_at: string; interval_days: number; price: number | null; next_index: number; status: "pending" | "completed" | "cancelled" | "failed"; error: string | null; created_at: string };
        Insert: { id: string; book_id: string; author_id: string; chapter_ids: string[]; starts_at: string; interval_days?: number; price?: number | null; next_index?: number; status?: "pending" | "completed" | "cancelled" | "failed"; error?: string | null; created_at?: string };
        Update: Partial<Database["public"]["Tables"]["chapter_publication_schedules"]["Insert"]>;
        Relationships: [];
      };
      profiles: {
        Row: {
          id: string; // uuid, references auth.users.id
          username: string;
          nickname: string;
          avatar_url: string | null;
          // Ảnh bìa trang cá nhân/tác giả — xem
          // migrations/archive/20260828_add_profile_cover_image.sql.
          cover_image_url: string | null;
          role: Role;
          // Nhãn mô tả, không phải quyền hạn — ai cũng tự gắn được, xem
          // comment trong schema.sql phần 1.
          creator_tags: CreatorTag[];
          real_name: string | null;
          phone: string | null;
          // migrations/archive/20260829_add_author_contract_fields.sql — điền
          // "BÊN A" trong Hợp đồng khai thác tác phẩm độc quyền.
          date_of_birth: string | null;
          address: string | null;
          cccd_last4: string | null; // last 4 digits only — see schema.sql note
          cccd_verified: boolean;
          // Ngân hàng thụ hưởng để rút token — xem
          // migrations/archive/20260826_add_profile_bank_info.sql. Rút token chỉ
          // dùng được khi cccd_verified = true và cả 3 cột này khác null
          // (WithdrawalService.requestWithdrawal).
          bank_code: string | null;
          bank_name: string | null;
          bank_account_number: string | null;
          // Người dùng tự nhập — KHÔNG ép = real_name (xem
          // migrations/archive/20260827_add_bank_account_name.sql).
          bank_account_name: string | null;
          // Xem migrations/archive/20260827_add_profile_bio.sql. nickname_updated_at
          // chỉ dùng để enforce cooldown 30 ngày ở api/profile/me/route.ts —
          // không hiển thị trực tiếp.
          bio: string | null;
          nickname_updated_at: string | null;
          // Mốc thu hồi cookie vinh_session: cookie ký trước mốc này bị từ chối
          // (isSessionRevoked, src/lib/session.ts). Đặt khi đặt lại mật khẩu —
          // migrations/20261215_profiles_sessions_valid_after.sql.
          sessions_valid_after: string | null;
          token_balance: number;
          // Author revenue-share still inside its hold period — see
          // migrations/archive/20260807_wallet_ledger_extension.sql part 1.
          // Visible to the user, not spendable/withdrawable yet.
          token_balance_pending: number;
          screenshot_penalty_count: number;
          screenshot_penalty_expires_at: string | null;
          screenshot_penalty_banned: boolean;
          screenshot_penalty_last_offense_at: string | null;
          // Độ uy tín (Module 7 đặc tả) — CHỈ đổi qua recalculate_trust_score()
          // (security definer, tính lại từ nguồn dữ liệu gốc mỗi lần gọi,
          // không phải increment rải rác) — xem
          // migrations/archive/20260901_add_trust_and_disputes.sql. Không có trong
          // Insert/Update, client không tự set được.
          trust_orders_completed: number;
          trust_orders_cancelled_at_fault: number;
          trust_off_platform_flags: number;
          trust_violations_resolved: number;
          // Quest System — lưu sẵn, không tính lại mỗi lần đọc. Chặn write
          // trực tiếp bởi trigger enforce_quest_streak_authority (giống
          // role/cccd_verified) — xem
          // migrations/archive/20260827_add_quest_streak_to_profiles.sql. KHÔNG có
          // trong Insert/Update, client không tự set được. Cả 4 cột chỉ
          // đổi qua sync_reading_streak()/rescue_streak_with_tokens() —
          // xem migrations/archive/20260827_add_streak_sync_functions.sql.
          current_quest_streak: number;
          streak_updated_at: string | null;
          // Kho "thẻ nghỉ" tích lũy (+1/7 ngày streak liên tục, trần tăng
          // theo mốc streak, tối đa 31) — dùng để bù 1 ngày lỡ mà không
          // mất streak, không tốn token.
          streak_rest_days_banked: number;
          // NULL = streak khoẻ mạnh. Có giá trị = vừa lỡ 1 ngày, hết thẻ
          // nghỉ, đang trong 48h ân hạn để trả token cứu.
          streak_at_risk_since: string | null;
          created_at: string;
        };
        Insert: {
          id: string;
          username: string;
          nickname: string;
          avatar_url?: string | null;
          cover_image_url?: string | null;
          role?: Role;
          creator_tags?: CreatorTag[];
          real_name?: string | null;
          phone?: string | null;
          date_of_birth?: string | null;
          address?: string | null;
          cccd_last4?: string | null;
          cccd_verified?: boolean;
          bank_code?: string | null;
          bank_name?: string | null;
          bank_account_number?: string | null;
          bank_account_name?: string | null;
          bio?: string | null;
          nickname_updated_at?: string | null;
          sessions_valid_after?: string | null;
          token_balance?: number;
          token_balance_pending?: number;
          screenshot_penalty_count?: number;
          screenshot_penalty_expires_at?: string | null;
          screenshot_penalty_banned?: boolean;
          screenshot_penalty_last_offense_at?: string | null;
        };
        Update: Partial<Database["public"]["Tables"]["profiles"]["Insert"]>;
        Relationships: [];
      };
      identity_verifications: {
        Row: {
          id: string;
          user_id: string;
          cccd_number: string;
          // migrations/archive/20260829_add_author_contract_fields.sql — "cấp
          // ngày" trong Hợp đồng khai thác tác phẩm độc quyền.
          cccd_issued_at: string | null;
          cccd_front_path: string;
          cccd_back_path: string;
          status: "pending" | "approved" | "rejected";
          reviewed_by: string | null;
          reviewed_at: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          cccd_number: string;
          cccd_issued_at?: string | null;
          cccd_front_path: string;
          cccd_back_path: string;
          // Mặc định DB là 'pending', nhưng route server chủ động insert
          // 'approved' ngay khi OCR khớp ảnh (xác minh tự động, không có
          // màn hình admin duyệt tay ở bản này) — xem register/route.ts và
          // api/profile/identity/route.ts.
          status?: "pending" | "approved" | "rejected";
        };
        // reviewed_by/reviewed_at chỉ đổi được qua luồng admin duyệt tay
        // (xây riêng sau) — chưa có RPC cho việc này ở bản schema hiện tại,
        // nên tạm không cho update qua client.
        Update: never;
        Relationships: [];
      };
      agreement_acceptances: {
        Row: {
          user_id: string;
          agreement_id: string;
          accepted_at: string;
          accepted_version: string;
        };
        Insert: {
          user_id: string;
          agreement_id: string;
          accepted_at?: string;
          accepted_version: string;
        };
        Update: Partial<Database["public"]["Tables"]["agreement_acceptances"]["Insert"]>;
        Relationships: [];
      };
      books: {
        Row: {
          id: string;
          author_id: string;
          title: string;
          slug: string;
          synopsis: string | null;
          // null = tác giả chưa dán link thiết kế nào — chưa hiện bìa.
          cover_design_item_id: string | null;
          // null = chưa gán thể loại — src/lib/covers dùng style fallback
          // riêng cho trường hợp này, không coi null là lỗi.
          genre: BookGenre | null;
          // Free text, tác giả tự định nghĩa — KHÁC genre (1 giá trị, danh
          // sách cố định). Xem migrations/archive/20260824_add_book_tags_and_view_count.sql.
          tags: string[];
          // Tăng mỗi lần tải trang chương, không khử trùng lặp. Chỉ đổi
          // được qua RPC increment_book_view_count() — không có trong
          // Insert/Update vì client không tự set số này.
          view_count: number;
          published: boolean;
          // true = chỉ phân phối trên Vịnh (mặc định) — độc quyền giờ ở
          // cấp TRUYỆN (chapters.is_exclusive vẫn còn cột nhưng app không
          // đọc/viết nữa). Xem migrations/archive/20260826_add_book_exclusivity.sql.
          is_exclusive: boolean;
          // Mốc lúc published chuyển false -> true, set 1 lần bởi trigger
          // set_book_published_at — KHÔNG có trong Insert/Update, client
          // không tự set/backdate được (đây là mốc tính khoá exclusivity
          // 3 ngày). null = chưa từng published, hoặc published từ trước
          // migration này (không backfill).
          published_at: string | null;
          // null = còn sống. Soft-delete — không có DELETE thật. Xem
          // migrations/archive/20260826_add_book_soft_delete.sql.
          deleted_at: string | null;
          // Ai/vì sao — chỉ có giá trị khi admin gỡ (deleted_at do admin,
          // không phải tác giả tự xoá bản thảo). Song song
          // chapters.removed_by/removed_reason_*. Xem
          // migrations/archive/20260908_add_book_moderation.sql.
          removed_by: string | null;
          removed_reason_group: string | null;
          removed_reason_detail: string | null;
          // not null = đã dọn nội dung nặng (cover/synopsis + content mọi
          // chương) do đã xoá quá 30 ngày — xem
          // migrations/archive/20260908_add_content_purge_retention.sql. Hàng vẫn
          // giữ nguyên (audit trail), chỉ rỗng nội dung.
          content_purged_at: string | null;
          // "Hoàn thiện" — Share bản thảo kiểu Drive (một chiều, trigger DB
          // chặn unset — giống is_last_chapter ở chapters). Khi chuyển
          // null -> not null, TỰ ĐỘNG khóa mọi manuscript_access_grants
          // đang hoạt động của book này (trigger
          // lock_manuscript_grants_on_finalize). Xem
          // migrations/archive/20260901_add_manuscript_share.sql.
          finalized_at: string | null;
          // Module 5+6 đặc tả — luôn true nếu sách sinh ra từ 1 Order
          // ghostwriting (set bởi attach_order_book(), KHÔNG phụ thuộc
          // author_display). Xem migrations/archive/20260901_add_ghostwriting_authorship.sql.
          is_ghostwritten: boolean;
          // 'pen_name' (mặc định) | 'anonymous' | 'customer_name' |
          // 'co_authorship' — 2 giá trị sau CHỈ được set qua
          // confirm_author_name_agreement() khi đủ 2 xác nhận.
          author_display: "pen_name" | "anonymous" | "customer_name" | "co_authorship";
          // Nhãn độ tuổi + cảnh báo nội dung (src/lib/age-rating.ts). CHECK
          // ép cảnh báo kéo theo độ tuổi tối thiểu. Khi age_rating_locked_at
          // not null (admin khoá), tác giả không sửa được 2 cột này — chỉ
          // RPC admin_set_book_age_rating. Xem
          // migrations/20261002_book_age_ratings.sql.
          age_rating: "all" | "16" | "18";
          content_warnings: string[];
          age_rating_locked_at: string | null;
          age_rating_locked_by: string | null;
          // pgvector column — the JS client returns/accepts this as a
          // plain number[] (or null), Postgres handles the vector type.
          embedding: number[] | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          author_id: string;
          title: string;
          slug: string;
          synopsis?: string | null;
          cover_design_item_id?: string | null;
          genre?: BookGenre | null;
          tags?: string[];
          published?: boolean;
          is_exclusive?: boolean;
          deleted_at?: string | null;
          removed_by?: string | null;
          removed_reason_group?: string | null;
          removed_reason_detail?: string | null;
          content_purged_at?: string | null;
          finalized_at?: string | null;
          age_rating?: "all" | "16" | "18";
          content_warnings?: string[];
          embedding?: number[] | null;
        };
        Update: Partial<Database["public"]["Tables"]["books"]["Insert"]>;
        Relationships: [];
      };
      chapters: {
        Row: {
          id: string;
          book_id: string;
          title: string;
          content: string;
          order_index: number;
          published: boolean;
          /** First publication time, maintained by the database trigger. */
          published_at: string | null;
          // Số token đọc chương, 0 = miễn phí. Giá niêm yết — chưa tự
          // động nối vào create_purchase()/purchase_transactions.
          price: number;
          // Link audio do tác giả tự dán (khác chapter_audio_links/
          // audio_narrations — cơ chế "Tự thu & gắn"/"Dán link chia sẻ" ở
          // ChapterAudioPanel) + giá niêm yết riêng cho bản audio đó, 0 =
          // miễn phí. CHƯA enforce chặn nghe theo giá này — chỉ lưu. Xem
          // migrations/archive/20260909_add_chapter_audio_url_and_price.sql.
          audio_url: string | null;
          audio_price: number;
          // DEPRECATED — độc quyền giờ đọc/viết ở books.is_exclusive (cấp
          // truyện, không phải từng chương). Cột này vẫn còn trong DB
          // (không drop) nhưng app không đọc/viết nữa. Xem
          // migrations/archive/20260826_add_book_exclusivity.sql.
          is_exclusive: boolean;
          // Checkbox 1 chiều — tối đa 1 chương/sách, không đổi lại được
          // false sau khi lưu true (trigger DB chặn). Dùng để tính trạng
          // thái "Đã hoàn thành" ở trang giới thiệu truyện. Xem
          // migrations/archive/20260824_add_chapter_is_last.sql.
          is_last_chapter: boolean;
          // Trạng thái gỡ/khôi phục của ADMIN — tách biệt với `published`
          // (published=false do admin gỡ phải phân biệt được với tác giả tự
          // để nháp). Xem migrations/archive/20260908_add_chapter_moderation_and_notifications.sql
          // + api/admin/chapters/[chapterId]/route.ts.
          removed_at: string | null;
          removed_by: string | null;
          removed_reason_group: string | null;
          removed_reason_detail: string | null;
          // not null = content đã bị rỗng hoá do gỡ/xoá quá 30 ngày — xem
          // migrations/archive/20260908_add_content_purge_retention.sql.
          content_purged_at: string | null;
          // migrations/20261009_chapter_background_image.sql — path trong bucket
          // design-images, chỉ ghi qua api/authoring/chapters/[chapterId]/background.
          background_image_path: string | null;
          // migrations/20261009_chapter_content_version.sql — trigger tự tăng khi
          // title/content đổi; client không ghi được (chỉ gửi expected_version).
          content_version: number;
          created_at: string;
        };
        Insert: {
          id?: string;
          book_id: string;
          title: string;
          content: string;
          background_image_path?: string | null;
          order_index: number;
          published?: boolean;
          price?: number;
          audio_url?: string | null;
          audio_price?: number;
          is_exclusive?: boolean;
          is_last_chapter?: boolean;
          removed_at?: string | null;
          removed_by?: string | null;
          removed_reason_group?: string | null;
          removed_reason_detail?: string | null;
          content_purged_at?: string | null;
        };
        Update: Partial<Database["public"]["Tables"]["chapters"]["Insert"]>;
        Relationships: [];
      };
      // Xem migrations/archive/20260919_add_characters.sql.
      characters: {
        Row: CharacterProfile & { book_id: string };
        // created_at is always set by the character_created_at_guard trigger.
        Insert: { id?: string; book_id: string; name: string } & Partial<Omit<CharacterProfile, "id" | "name" | "created_at">>;
        Update: Partial<Database["public"]["Tables"]["characters"]["Insert"]>;
        Relationships: [];
      };
      chapter_characters: {
        Row: { chapter_id: string; character_id: string };
        Insert: { chapter_id: string; character_id: string };
        // Không update — chỉ insert (gắn) hoặc delete (gỡ).
        Update: never;
        Relationships: [];
      };
      // migrations/20261009_content_flag_terms.sql — admin sửa trong Supabase; chỉ service-role đọc.
      content_flag_terms: {
        Row: { id: string; term: string; note: string | null; active: boolean; created_at: string };
        Insert: { id?: string; term: string; note?: string | null; active?: boolean };
        Update: { term?: string; note?: string | null; active?: boolean };
        Relationships: [];
      };
      // migrations/20261009_chapter_notes.sql — ghi chú/dàn ý riêng của tác giả cho 1 chương.
      chapter_notes: {
        Row: { chapter_id: string; notes: string; updated_at: string };
        Insert: { chapter_id: string; notes: string; updated_at?: string };
        Update: { notes?: string; updated_at?: string };
        Relationships: [];
      };
      // migrations/20261009_chapter_versions.sql — chỉ trigger ghi, chỉ service-role đọc (như chapters.content).
      chapter_versions: {
        Row: { id: string; chapter_id: string; title: string; content: string; word_count: number; content_version: number; created_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // migrations/20261009_author_daily_words.sql — mục tiêu viết mỗi ngày (không thưởng token).
      author_writing_goals: {
        Row: { user_id: string; daily_words: number; updated_at: string };
        Insert: { user_id: string; daily_words: number; updated_at?: string };
        Update: { daily_words?: number; updated_at?: string };
        Relationships: [];
      };
      // Chỉ trigger record_chapter_words ghi; tác giả đọc dòng của mình.
      author_daily_words: {
        Row: { user_id: string; day: string; words: number };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // migrations/20261009_story_terms.sql — địa danh/vật phẩm/… cho "Nhập nhanh"; chỉ tác giả (RLS).
      story_terms: {
        Row: StoryTerm & { book_id: string; created_at: string; updated_at: string };
        Insert: { id?: string; book_id: string; name: string } & Partial<Omit<StoryTerm, "id" | "name">>;
        Update: Partial<Omit<StoryTerm, "id">>;
        Relationships: [];
      };
      // migrations/20261009_character_appearance_reviews.sql — chỉ ghi qua RPC review_character_appearances.
      character_book_links: {
        Row: { character_id: string; book_id: string; appearance: CharacterBookAppearance; created_at: string; updated_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      character_chapter_reviews: {
        Row: { character_id: string; chapter_id: string; decision: "confirmed" | "dismissed"; created_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      character_follows: {
        Row: { follower_id: string; character_id: string; created_at: string };
        Insert: { follower_id: string; character_id: string };
        // Toggle = insert (follow) hoặc delete (unfollow) — không có update.
        Update: never;
        Relationships: [];
      };
      character_trope_votes: {
        Row: {
          id: string;
          user_id: string;
          chapter_id: string;
          character_id: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          chapter_id: string;
          character_id: string;
        };
        // Đổi ý thì UPDATE character_id (unique user_id+chapter_id), không
        // insert thêm — xem route trope-vote.
        Update: { character_id?: string };
        Relationships: [];
      };
      chapter_votes: {
        Row: {
          id: string;
          chapter_id: string;
          user_id: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          chapter_id: string;
          user_id: string;
        };
        // Toggle = insert (vote) hoặc delete (bỏ vote) — không có update.
        Update: never;
        Relationships: [];
      };
      book_progress: {
        Row: {
          user_id: string;
          book_id: string;
          chapter_id: string;
          // null = chưa có/chưa cuộn qua đoạn nào — chỉ có ý nghĩa khi
          // khớp ĐÚNG chapter_id ở trên. Xem
          // migrations/archive/20260910_add_book_progress_paragraph.sql.
          last_paragraph_index: number | null;
          updated_at: string;
        };
        Insert: {
          user_id: string;
          book_id: string;
          chapter_id: string;
          last_paragraph_index?: number | null;
          updated_at?: string;
        };
        Update: Partial<Database["public"]["Tables"]["book_progress"]["Insert"]>;
        Relationships: [];
      };
      author_follows: {
        Row: {
          follower_id: string;
          author_id: string;
          created_at: string;
        };
        Insert: {
          follower_id: string;
          author_id: string;
        };
        // Toggle = insert (theo dõi) hoặc delete (bỏ theo dõi) — không có update.
        Update: never;
        Relationships: [];
      };
      direct_messages: {
        Row: {
          id: string;
          sender_id: string;
          recipient_id: string;
          body: string;
          // null = người nhận chưa đọc. Xem
          // migrations/archive/20260828_add_direct_messages.sql.
          read_at: string | null;
          // Mục 8 đặc tả — nghi ngờ trao đổi giao dịch ngoài nền tảng (regex
          // ở route, xem migrations/archive/20260901_add_trust_and_disputes.sql).
          // KHÔNG chặn gửi, chỉ gắn nhãn cho chính người gửi thấy.
          flagged_off_platform: boolean;
          // "personal" | "moderation" — hòm thư riêng cho tin gỡ chương,
          // tách khỏi chat cá nhân dù cùng 1 admin gửi cả 2. Danh tính
          // người gửi vẫn hiển thị thật ở cả 2 context. Xem
          // migrations/archive/20260908_add_direct_message_context.sql.
          context: "personal" | "moderation";
          created_at: string;
        };
        Insert: {
          id?: string;
          sender_id: string;
          recipient_id: string;
          body: string;
          flagged_off_platform?: boolean;
          context?: "personal" | "moderation";
        };
        // Update chỉ dùng để set read_at (đánh dấu đã đọc) — route server
        // tự giới hạn field, type ở đây rộng hơn 1 chút cho đơn giản.
        Update: { read_at?: string | null };
        Relationships: [];
      };
      reading_lists: {
        Row: {
          id: string;
          user_id: string;
          name: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          name: string;
        };
        Update: { name: string };
        Relationships: [];
      };
      reading_list_items: {
        Row: {
          list_id: string;
          book_id: string;
          added_at: string;
        };
        Insert: {
          list_id: string;
          book_id: string;
        };
        // Thêm/xoá sách khỏi danh sách = insert/delete — không có update.
        Update: never;
        Relationships: [];
      };
      // Hệ thống giao dịch commission (schema.sql phần 12) — xem
      // migrations/archive/20260901_add_order_system_core.sql. service_listings/
      // service_samples viết trực tiếp qua .insert()/.update() (không RPC,
      // giống direct_messages — không phải ledger, không cần atomic đa
      // bảng); orders/order_events CHỈ ghi qua các RPC ở Functions bên
      // dưới, y hệt nguyên tắc của transactions.
      service_listings: {
        Row: {
          id: string;
          seller_id: string;
          service_type: ServiceType;
          name: string;
          scope_description: string;
          price_tiers: Record<string, unknown>[];
          deposit_pct: number | null;
          delivery_days: number | null;
          revisions_max: number | null;
          tags: Record<string, unknown>;
          default_usage_scope: string | null;
          // null = seller chưa tự khai. Từ migrations/archive/20260901_add_order_cancel_system.sql
          // PHẢI là object 4 key cố định: { before_draft, draft_pending,
          // draft_approved, delivered } (mỗi giá trị 0-100) — calculate_refund()
          // tra thẳng key này, không so khớp text tự do nữa (xem ghi chú
          // đầu migration đó).
          refund_policy: { before_draft: number; draft_pending: number; draft_approved: number; delivered: number } | null;
          lost_contact_days: number;
          accepted_content: string | null;
          rejected_content: string | null;
          is_private: boolean;
          // Chỉ được set true bởi src/lib/orders/service-listing-service.ts
          // sau khi validate đủ 11/11 trường — không phải validate ở đây.
          is_accepting_orders: boolean;
          // Mục 12, ĐỘC LẬP với is_accepting_orders/11 trường trên — null =
          // seller chưa đặt hạn mức nhận comm/tháng. Xem
          // migrations/archive/20260910_add_service_commission_status.sql.
          monthly_commission_limit: number | null;
          // Chỉ được set true bởi route PATCH sau khi xác nhận
          // monthly_commission_limit khác null — không phải validate ở đây.
          is_accepting_commissions: boolean;
          created_at: string;
          updated_at: string;
        };
        Insert: {
          id?: string;
          seller_id: string;
          service_type: ServiceType;
          name?: string;
          scope_description?: string;
          price_tiers?: Record<string, unknown>[];
          deposit_pct?: number | null;
          delivery_days?: number | null;
          revisions_max?: number | null;
          tags?: Record<string, unknown>;
          default_usage_scope?: string | null;
          refund_policy?: { before_draft: number; draft_pending: number; draft_approved: number; delivered: number } | null;
          lost_contact_days?: number;
          accepted_content?: string | null;
          rejected_content?: string | null;
          is_private?: boolean;
          monthly_commission_limit?: number | null;
        };
        // is_accepting_orders/is_accepting_commissions CỐ Ý không có ở
        // Insert — chỉ set qua route sau khi validate điều kiện tương
        // ứng, xem ghi chú Row ở trên.
        Update: Partial<
          Omit<Database["public"]["Tables"]["service_listings"]["Insert"], "seller_id">
        > & { is_accepting_orders?: boolean; is_accepting_commissions?: boolean; updated_at?: string };
        Relationships: [];
      };
      service_samples: {
        Row: {
          id: string;
          listing_id: string;
          source: "upload" | "auto" | "external";
          file_url: string;
          unverified_external: boolean;
          created_at: string;
        };
        Insert: {
          id?: string;
          listing_id: string;
          source?: "upload" | "auto" | "external";
          file_url: string;
          unverified_external?: boolean;
        };
        Update: never; // gỡ/thêm lại = delete/insert, không update.
        Relationships: [];
      };
      orders: {
        Row: {
          id: string;
          code: string;
          buyer_id: string;
          seller_id: string;
          listing_id: string;
          status: OrderStatus;
          usage_scope: "personal" | "commercial_limited" | "commercial_full" | null;
          scope_note: string | null;
          brief: string;
          brief_locked_at: string | null;
          price: number;
          paid: number;
          deposit_pct: number;
          revisions_max: number;
          revisions_used: number;
          draft_number: number;
          drafts_approved: number;
          delivered_at: string | null;
          auto_confirm_at: string | null;
          completed_at: string | null;
          cancelled_at: string | null;
          tos_snapshot: Record<string, unknown>;
          // migrations/archive/20260901_add_service_tag_catalog.sql — 1 đơn
          // completed có được dùng làm sample tự động (Mục 2.2) hay đưa
          // vào bảng xếp hạng/gợi ý hay không. Toggle route chưa làm ở
          // Phase 2 (thuộc Module 4/6) — cột có sẵn để truy vấn "auto"
          // sample ngay, KHÔNG route nào set giá trị khác false hiện tại.
          is_private: boolean;
          // Chỉ đơn ghostwriting mới gắn — biết đang viết cho đúng truyện
          // nào (route attach-book). Xem
          // migrations/archive/20260901_add_manuscript_share.sql.
          book_id: string | null;
          created_at: string;
        };
        // Rows chỉ được tạo/sửa qua các RPC ở Functions (create_order,
        // record_order_payment, deliver_order, confirm_order_received...) —
        // xem ghi chú ở transactions.Insert bên dưới, lý do y hệt.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      order_events: {
        Row: {
          id: string;
          order_id: string;
          event_type: string;
          actor_id: string | null; // null = hệ thống/cron
          payload: Record<string, unknown>;
          created_at: string;
        };
        // Bất biến — chỉ các RPC ở orders mới insert (INSERT bên trong
        // cùng transaction với UPDATE orders), không route nào insert
        // thẳng bảng này.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Danh mục tag cố định cho service_listings (Mục 2.2 đặc tả) — xem
      // migrations/archive/20260901_add_service_tag_catalog.sql.
      service_tag_options: {
        Row: {
          id: string;
          service_type: ServiceType;
          group_key: string;
          group_label: string;
          label: string;
          sort_order: number;
          created_at: string;
          // Đối chiếu TAG_GROUPS/VOICE_GROUPS trong Vịnh Cá nhân.dc.html —
          // xem migrations/archive/20260901_add_service_tag_option_metadata.sql.
          tier: string | null;
          rule: string | null;
          multi: boolean;
          optional: boolean;
          warn_text: string | null;
        };
        // Không route nào insert/update trực tiếp — chỉ ghi qua duyệt
        // service_tag_suggestions (service-role, phase admin review) hoặc
        // thao tác tay trong SQL Editor.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      service_tag_suggestions: {
        Row: {
          id: string;
          submitted_by: string;
          service_type: ServiceType;
          group_key: string;
          label: string;
          status: "pending" | "approved" | "rejected";
          resolved_by: string | null;
          resolved_at: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          submitted_by: string;
          service_type: ServiceType;
          group_key: string;
          label: string;
        };
        Update: { status?: "pending" | "approved" | "rejected"; resolved_by?: string | null; resolved_at?: string | null };
        Relationships: [];
      };
      // Share bản thảo kiểu Drive (yêu cầu bổ sung #1) — xem
      // migrations/archive/20260901_add_manuscript_share.sql. Tối đa 1 dòng ĐANG
      // HOẠT ĐỘNG (revoked_at is null and locked_at is null) mỗi book_id,
      // ép bằng partial unique index — không phải check ở app.
      manuscript_access_grants: {
        Row: {
          id: string;
          book_id: string;
          order_id: string | null;
          granted_to_user_id: string;
          granted_by_user_id: string;
          granted_at: string;
          revoked_at: string | null;
          locked_at: string | null;
        };
        // Insert qua RLS-scoped client (chủ sách tự grant) HOẶC qua RPC
        // attach_order_book (ghostwriting) — cả 2 đều là insert thật, giữ
        // Insert có shape thay vì never.
        Insert: {
          id?: string;
          book_id: string;
          order_id?: string | null;
          granted_to_user_id: string;
          granted_by_user_id: string;
        };
        // Chỉ revoked_at nằm trong GRANT cho authenticated — locked_at chỉ
        // trigger lock_manuscript_grants_on_finalize set được.
        Update: { revoked_at?: string | null };
        Relationships: [];
      };
      // Bàn giao illustration/voice (Mục 4.1-4.2) — xem
      // migrations/archive/20260901_add_order_delivery_assets.sql. ghostwriting
      // dùng manuscript_access_grants (không cần asset ở đây).
      order_delivered_assets: {
        Row: {
          id: string;
          order_id: string;
          kind: "illustration_preview" | "illustration_original" | "voice_stream" | "voice_original";
          storage_path: string;
          created_at: string;
        };
        // KHÔNG qua RPC (khác orders/order_events) — watermark xử lý bằng
        // sharp ở tầng Next.js route (src/app/api/orders/[orderId]/deliver),
        // Postgres không xử lý ảnh được. Chỉ route đó (service-role) insert.
        Insert: { id?: string; order_id: string; kind: string; storage_path: string };
        Update: never;
        Relationships: [];
      };
      order_file_requests: {
        Row: {
          id: string;
          order_id: string;
          requested_by: string;
          status: "pending" | "agreed" | "declined";
          created_at: string;
          resolved_at: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Tính hoàn tiền + hủy đơn (Mục 5.1) — xem
      // migrations/archive/20260901_add_order_cancel_system.sql.
      order_cancel_requests: {
        Row: {
          id: string;
          order_id: string;
          requested_by: string;
          cancelled_by: "buyer" | "seller";
          refund_amount: number;
          status: "pending" | "agreed" | "declined";
          created_at: string;
          resolved_at: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Đứng tên tác giả thay (Module 5 đặc tả) — xem
      // migrations/archive/20260901_add_ghostwriting_authorship.sql.
      author_name_agreements: {
        Row: {
          id: string;
          order_id: string;
          book_id: string;
          ghostwriter_id: string;
          ghostwriter_confirmed_at: string | null;
          ghostwriter_statement_text: string | null;
          customer_id: string;
          customer_confirmed_at: string | null;
          customer_statement_text: string | null;
          author_display_choice: "customer_name" | "co_authorship";
          ghostwriter_sample_visible: boolean;
          customer_profile_visible: boolean;
          created_at: string;
        };
        // Chỉ ghi qua initiate_author_name_agreement()/
        // confirm_author_name_agreement() (RPC) — bất biến sau khi đủ 2
        // xác nhận, không route nào update/insert trực tiếp.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Báo cáo vi phạm/Tranh chấp (Module 9 đặc tả) — xem
      // migrations/archive/20260901_add_trust_and_disputes.sql.
      disputes: {
        Row: {
          id: string;
          order_id: string;
          reporter_id: string;
          reason_category: string;
          description: string;
          status: "open" | "resolved";
          evidence_snapshot: Record<string, unknown>;
          resolution_note: string | null;
          at_fault_user_id: string | null;
          resolved_by: string | null;
          resolved_at: string | null;
          created_at: string;
        };
        // Chỉ ghi qua open_dispute()/resolve_dispute() (RPC).
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Xem migrations/archive/20260907_add_content_protection_status.sql — chỉ
      // admin đọc được (RLS), ghi bằng service-role từ route upload
      // design/audio, không qua RPC.
      content_protection_status: {
        Row: {
          id: string;
          content_type: "audio" | "design";
          content_id: string;
          protected: boolean;
          method: string;
          applied_at: string;
        };
        Insert: {
          id?: string;
          content_type: "audio" | "design";
          content_id: string;
          protected?: boolean;
          method: string;
          applied_at?: string;
        };
        Update: Partial<Database["public"]["Tables"]["content_protection_status"]["Insert"]>;
        Relationships: [];
      };
      // Xem migrations/archive/20260908_add_chapter_moderation_and_notifications.sql —
      // chỉ admin đọc được (RLS), ghi bằng service-role từ
      // api/admin/chapters/[chapterId]/route.ts.
      chapter_moderation_actions: {
        Row: {
          id: string;
          chapter_id: string;
          book_id: string;
          author_id: string;
          admin_id: string;
          action: "removed" | "restored";
          reason_group: string | null;
          reason_detail: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          chapter_id: string;
          book_id: string;
          author_id: string;
          admin_id: string;
          action: "removed" | "restored";
          reason_group?: string | null;
          reason_detail?: string | null;
          created_at?: string;
        };
        // Chỉ thêm dòng mới (audit trail) — không sửa lại lịch sử đã ghi.
        Update: never;
        Relationships: [];
      };
      // Song song chapter_moderation_actions ở trên, nhưng cấp TRUYỆN —
      // xem migrations/archive/20260908_add_book_moderation.sql, ghi bằng
      // service-role từ api/admin/books/[bookId]/route.ts.
      book_moderation_actions: {
        Row: {
          id: string;
          book_id: string;
          author_id: string;
          admin_id: string;
          action: "removed" | "restored";
          reason_group: string | null;
          reason_detail: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          book_id: string;
          author_id: string;
          admin_id: string;
          action: "removed" | "restored";
          reason_group?: string | null;
          reason_detail?: string | null;
          created_at?: string;
        };
        Update: never;
        Relationships: [];
      };
      // Lịch sử độc quyền — chỉ trigger log_book_exclusivity_event ghi (tạo
      // truyện + mỗi lần đổi is_exclusive). from_exclusive null = lúc tạo.
      // Xem migrations/20260930_book_exclusivity_default_and_history.sql.
      book_exclusivity_events: {
        Row: {
          id: string;
          book_id: string;
          from_exclusive: boolean | null;
          to_exclusive: boolean;
          actor_id: string | null;
          actor_kind: "author" | "admin" | "system";
          reason: string | null;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Lịch sử nhãn độ tuổi — chỉ trigger log_book_age_rating_event ghi
      // (tạo truyện + mỗi lần đổi nhãn/khoá). from_* null = lúc tạo. Xem
      // migrations/20261002_book_age_ratings.sql.
      book_age_rating_events: {
        Row: {
          id: string;
          book_id: string;
          from_rating: "all" | "16" | "18" | null;
          to_rating: "all" | "16" | "18";
          from_warnings: string[] | null;
          to_warnings: string[];
          locked: boolean;
          actor_id: string | null;
          actor_kind: "author" | "admin" | "system";
          reason: string | null;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // "Mục Thông báo" — lớp (A) ngắn gọn (title + link), nội dung đầy đủ
      // (lớp B) nằm ở direct_messages. Đọc/đánh dấu đã đọc qua RLS trực
      // tiếp (auth.uid() = user_id) — giống direct_messages, không qua RPC.
      notifications: {
        Row: {
          id: string;
          user_id: string;
          type: string;
          title: string;
          link: string | null;
          read_at: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          type: string;
          title: string;
          link?: string | null;
          read_at?: string | null;
          created_at?: string;
        };
        Update: Partial<Database["public"]["Tables"]["notifications"]["Insert"]>;
        Relationships: [];
      };
      transactions: {
        Row: {
          id: string;
          user_id: string;
          type: TransactionType;
          amount: number;
          penalty_percent: number;
          balance_after: number;
          // Snapshot of token_balance_pending after this op; null unless
          // status = 'pending'. See wallet_ledger_extension.sql part 2.
          pending_balance_after: number | null;
          status: TransactionStatus;
          available_at: string | null;
          related_transaction_id: string | null;
          reference_type: string | null;
          reference_id: string | null;
          created_at: string;
        };
        // No Insert type on purpose — rows are only ever created via the
        // apply_transaction() RPC (security definer), never a direct
        // table insert. See schema.sql section 6. `never` (not omitting
        // the field) because @supabase/postgrest-js's GenericTable type
        // requires Insert to be present — omitting it entirely breaks
        // type inference for EVERY table in the schema, not just this one.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      deposit_transactions: {
        Row: {
          id: string;
          user_id: string;
          payment_gateway: string;
          gateway_order_id: string;
          amount_vnd: number;
          token_amount: number;
          status: DepositStatus;
          raw_payload: Record<string, unknown> | null;
          transaction_id: string | null;
          created_at: string;
          processed_at: string | null;
        };
        // Written only by the service-role client (deposit-service.ts) —
        // never through the RLS-checked client (no insert/update policy
        // exists on this table, see schema.sql part 6c), but it IS a
        // direct table insert/update rather than an RPC, unlike the other
        // wallet tables below, so (unlike those) this needs real shapes.
        Insert: {
          id?: string;
          user_id: string;
          payment_gateway: string;
          gateway_order_id: string;
          amount_vnd: number;
          token_amount: number;
          status?: DepositStatus;
          raw_payload?: Record<string, unknown> | null;
        };
        Update: {
          status?: DepositStatus;
          transaction_id?: string | null;
          processed_at?: string | null;
        };
        Relationships: [];
      };
      withdrawal_requests: {
        Row: {
          id: string;
          user_id: string;
          amount_tokens: number;
          amount_vnd: number;
          bank_account_number: string;
          bank_account_name: string;
          bank_code: string;
          status: WithdrawalStatus;
          payout_gateway_ref: string | null;
          failure_reason: string | null;
          transaction_id: string;
          refund_transaction_id: string | null;
          created_at: string;
          processed_at: string | null;
        };
        // Rows are only created via create_withdrawal_request() and
        // updated via mark_withdrawal_result() — see withdrawal-service.ts.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      purchase_transactions: {
        Row: {
          id: string;
          buyer_id: string;
          author_id: string;
          chapter_id: string;
          amount: number;
          author_share: number;
          platform_share: number;
          debit_transaction_id: string;
          credit_transaction_id: string;
          created_at: string;
        };
        // Rows are only created via create_purchase() — see LedgerService.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      platform_revenue_entries: {
        Row: {
          id: string;
          purchase_transaction_id: string;
          amount: number;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      platform_bonus_grants: {
        Row: {
          id: string;
          transaction_id: string;
          recipient_id: string;
          granted_by: string;
          reason: string;
          created_at: string;
        };
        // Rows are only created via grant_platform_bonus() — see LedgerService.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      task_templates: {
        Row: {
          id: string;
          code: string;
          title: string;
          description: string | null;
          target_count: number;
          reward_tokens: number;
          active: boolean;
          // Quest System columns — NULL/'manual' for pre-existing daily
          // task rows, which are not part of the quest taxonomy. See
          // migrations/archive/20260827_extend_task_templates_for_quests.sql.
          quest_type: QuestType | null;
          // {chapter_id, paragraph_index, char_start, char_end} — no FK,
          // paragraph_index is a client-computed split index, not a
          // paragraph table (none exists).
          chapter_ref: Record<string, unknown> | null;
          genre: string | null;
          author_id: string | null;
          generated_by: string;
          quality_flag: string | null;
          similarity_to_pool_score: number | null;
          auto_flag_reason: string | null;
          // Gate theo role sản phẩm THẬT đã đăng (không phải
          // profiles.creator_tags) — NULL = áp dụng chung/mặc định đọc
          // giả. Xem migrations/archive/20260908_add_task_template_role_gating.sql
          // và src/lib/quests/creator-roles.ts.
          for_role: CreatorRole | null;
          /** 'contest' = nhiệm vụ sự kiện cuộc thi (Slice 3.1) — chỉ vào ô sự kiện, quest_type NULL. */
          quest_pool: "general" | "contest";
          contest_action: ContestQuestAction | null;
        };
        Insert: {
          id?: string;
          code: string;
          title: string;
          description?: string | null;
          target_count?: number;
          reward_tokens?: number;
          active?: boolean;
          quest_type?: QuestType | null;
          chapter_ref?: Record<string, unknown> | null;
          genre?: string | null;
          author_id?: string | null;
          generated_by?: string;
          quality_flag?: string | null;
          similarity_to_pool_score?: number | null;
          auto_flag_reason?: string | null;
          for_role?: CreatorRole | null;
        };
        Update: Partial<Database["public"]["Tables"]["task_templates"]["Insert"]>;
        Relationships: [];
      };
      user_daily_tasks: {
        Row: {
          id: string;
          user_id: string;
          template_id: string;
          task_date: string;
          progress: number;
          completed: boolean;
          claimed: boolean;
          created_at: string;
          // Fast counter for UI (disable reset button once exhausted) —
          // detailed history lives in quest_reset_events. See
          // migrations/archive/20260827_extend_task_templates_for_quests.sql.
          reset_count: number;
        };
        // Rows are created/updated via increment_task_progress() and
        // claim_daily_task() RPCs, not direct insert/update — see
        // schema.sql section 7. `never` (not omitted) — see the comment
        // on `transactions.Insert` above for why omitting breaks everything.
        // reset_count needs the same treatment (a new security-definer
        // reset function, not a direct update) once the reset flow ships.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      quest_examples_pool: {
        Row: {
          id: string;
          quest_type: QuestType;
          content: string;
          genre: string | null;
          example_quality: "good" | "bad_counterexample";
          spoiler_risk: "low" | "medium" | "high";
          version: number;
          added_by: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          quest_type: QuestType;
          content: string;
          genre?: string | null;
          example_quality: "good" | "bad_counterexample";
          spoiler_risk?: "low" | "medium" | "high";
          version?: number;
          added_by: string;
        };
        Update: Partial<Database["public"]["Tables"]["quest_examples_pool"]["Insert"]>;
        Relationships: [];
      };
      // No reward_rules table — task_templates.reward_tokens and
      // hidden_quests.reward_tokens each hold their own fixed amount
      // directly, no shared lookup table. Streak bonus is entirely
      // separate (streak_milestones below), never a multiplier on either.
      hidden_quests: {
        Row: {
          id: string;
          title: string;
          unlock_condition: Record<string, unknown>;
          // Fixed amount the admin sets per campaign — not affected by
          // streak bonus, no shared rule table. See
          // migrations/archive/20260827_add_hidden_quests.sql.
          reward_tokens: number;
          campaign_name: string;
          active_from: string;
          active_to: string;
          created_by: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          title: string;
          unlock_condition: Record<string, unknown>;
          reward_tokens: number;
          campaign_name: string;
          active_from: string;
          active_to: string;
          created_by: string;
        };
        Update: Partial<Database["public"]["Tables"]["hidden_quests"]["Insert"]>;
        Relationships: [];
      };
      user_hidden_quest_progress: {
        Row: {
          id: string;
          user_id: string;
          hidden_quest_id: string;
          status: "in_progress" | "completed";
          completed_at: string | null;
          created_at: string;
        };
        // Rows are created/completed via a server route that checks
        // unlock_condition + calls apply_transaction() — not a direct
        // insert/update. See schema.sql section 10d.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      quest_reset_events: {
        Row: {
          id: string;
          user_id: string;
          quest_id: string;
          quest_source: QuestSource;
          replaced_by_quest_id: string | null;
          created_at: string;
        };
        // Written only by reset_quest_pool_slot() (enforces the shared
        // 3/day budget + cooldown) — not a direct insert. See
        // migrations/archive/20260828_add_user_quest_pool.sql.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      user_quest_pool: {
        Row: {
          id: string;
          user_id: string;
          pool_date: string;
          task_template_id: string;
          slot_index: number;
          created_at: string;
          /** 'event' = ô nhiệm vụ sự kiện cuộc thi (tối đa 1/ngày, Slice 3.1). */
          slot_kind: "general" | "event";
          contest_id: string | null;
          reroll_count: number;
        };
        // Rows are only created/updated via create_quest_pool_for_today()
        // and reset_quest_pool_slot() — not a direct insert/update. See
        // migrations/archive/20260828_add_user_quest_pool.sql.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      quest_generation_jobs: {
        Row: {
          id: string;
          chapter_id: string;
          status: "queued" | "processing" | "done" | "failed";
          attempts: number;
          error_message: string | null;
          created_at: string;
          updated_at: string;
        };
        // Written by the Python worker (its own service-role key) and,
        // eventually, the chapter-publish route — not the TS wallet/quest
        // services. Kept typed here anyway so Next.js can read/debug via
        // the Supabase client if needed. See
        // migrations/archive/20260828_add_quest_generation_jobs.sql.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      highlights: {
        Row: {
          id: string;
          user_id: string;
          chapter_id: string;
          paragraph_index: number | null;
          char_start: number;
          char_end: number;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          chapter_id: string;
          paragraph_index?: number | null;
          char_start: number;
          char_end: number;
        };
        Update: Partial<Database["public"]["Tables"]["highlights"]["Insert"]>;
        Relationships: [];
      };
      // Ghi DUY NHẤT qua record_reading_heartbeat() (service-role) — client chỉ
      // SELECT phiên của mình. Xem migrations/archive/20260926_add_reading_session_tracking.sql.
      reading_sessions: {
        Row: {
          id: string;
          user_id: string;
          chapter_id: string;
          start_time: string;
          end_time: string | null;
          drop_off_offset: number | null;
          book_id: string | null;
          /** Thời gian đọc thật do server cộng (giây). */
          active_seconds: number;
          last_heartbeat_at: string | null;
          max_paragraph: number | null;
          source: ReadingSource | null;
          /** Số chữ từ đầu chương tới hết đoạn xa nhất đã tới (server tính lúc nhận nhịp — Slice 2.5a). */
          words_reached: number | null;
        };
        Insert: {
          id?: string;
          user_id: string;
          chapter_id: string;
          start_time?: string;
          end_time?: string | null;
          drop_off_offset?: number | null;
          book_id?: string | null;
          active_seconds?: number;
          last_heartbeat_at?: string | null;
          max_paragraph?: number | null;
          source?: ReadingSource | null;
          words_reached?: number | null;
        };
        Update: Partial<Database["public"]["Tables"]["reading_sessions"]["Insert"]>;
        Relationships: [];
      };
      anchored_comments: {
        Row: {
          id: string;
          user_id: string;
          chapter_id: string;
          paragraph_index: number | null;
          char_start: number;
          char_end: number;
          content: string;
          quest_id: string | null;
          quest_source: QuestSource | null;
          // not null = reply (1 cấp duy nhất — cha của 1 reply luôn có
          // parent_comment_id null, enforce ở route, không phải DB). Xem
          // migrations/archive/20260910_add_anchored_comment_replies.sql.
          parent_comment_id: string | null;
          // not null = bình luận chương được tác giả ghim (tối đa 1/chương,
          // chỉ server ghi). Xem migrations/20261006_chapter_pinned_comment.sql.
          pinned_at: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          chapter_id: string;
          paragraph_index?: number | null;
          char_start: number;
          char_end: number;
          content: string;
          quest_id?: string | null;
          quest_source?: QuestSource | null;
          parent_comment_id?: string | null;
          pinned_at?: string | null;
        };
        Update: Partial<Database["public"]["Tables"]["anchored_comments"]["Insert"]>;
        Relationships: [];
      };
      streak_milestones: {
        Row: {
          id: string;
          streak_days: number;
          reward_token: number;
          // FK'd to achievement_templates.id since
          // migrations/archive/20260908_add_achievements.sql — the linked row (if
          // any) only supplies display metadata (title/icon/color_token),
          // it does NOT replace claim_streak_milestone()'s unlock logic.
          badge_id: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          streak_days: number;
          reward_token: number;
          badge_id?: string | null;
        };
        Update: Partial<Database["public"]["Tables"]["streak_milestones"]["Insert"]>;
        Relationships: [];
      };
      user_streak_milestone_claims: {
        Row: {
          id: string;
          user_id: string;
          streak_milestone_id: string;
          transaction_id: string;
          claimed_at: string;
        };
        // Rows are only created via claim_streak_milestone() — not a
        // direct insert/update.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Achievements (schema.sql section 10) — one framework for every
      // role, filtered/colored by for_role in the UI. NULL for_role =
      // shared/reader default, same convention as task_templates.for_role.
      // See migrations/archive/20260908_add_achievements.sql.
      achievement_templates: {
        Row: {
          id: string;
          code: string;
          for_role: CreatorRole | null;
          title: string;
          description: string | null;
          icon: string | null;
          color_token: string;
          // NULL/NULL = not auto-computed (e.g. the row a
          // streak_milestones.badge_id points to — unlock lives in
          // claim_streak_milestone() instead). Non-null pair = evaluated
          // by sync_user_achievements().
          metric: AchievementMetric | null;
          threshold: number | null;
          reward_tokens: number;
          active: boolean;
          created_at: string;
        };
        Insert: {
          id?: string;
          code: string;
          for_role?: CreatorRole | null;
          title: string;
          description?: string | null;
          icon?: string | null;
          color_token: string;
          metric?: AchievementMetric | null;
          threshold?: number | null;
          reward_tokens?: number;
          active?: boolean;
        };
        Update: Partial<Database["public"]["Tables"]["achievement_templates"]["Insert"]>;
        Relationships: [];
      };
      user_achievements: {
        Row: {
          id: string;
          user_id: string;
          achievement_id: string;
          // null when the achievement_templates row's reward_tokens was 0
          // at unlock time — no transaction to attach.
          transaction_id: string | null;
          unlocked_at: string;
        };
        // Rows are only created via sync_user_achievements() — not a
        // direct insert/update.
        Insert: never;
        Update: never;
        Relationships: [];
      };
      reading_history: {
        Row: {
          id: string;
          user_id: string;
          book_id: string;
          chapter_id: string | null;
          read_at: string;
        };
        Insert: {
          id?: string;
          user_id: string;
          book_id: string;
          chapter_id?: string | null;
        };
        Update: never;
        Relationships: [];
      };
      design_items: {
        Row: {
          id: string;
          illustrator_id: string;
          title: string;
          image_url: string;
          // Xem migrations/archive/20260901_add_design_item_gallery_metadata.sql.
          category: DesignItemCategory | null;
          description: string | null;
          share_count: number;
          source: ContentSource;
          // Chỉ chủ sở hữu select được cột này (RLS chặn người khác) —
          // không bao giờ hiện ở view public_design_items.
          share_token: string;
          created_at: string;
          // Xem migrations/archive/20260919_add_design_albums_and_multi_upload.sql.
          album_id: string | null;
          alt_text: string | null;
          deleted_at: string | null;
          // Xem migrations/archive/20260921_add_design_item_publish_state.sql —
          // null = draft riêng của họa sĩ, có giá trị = đã công khai qua
          // public_design_items.
          published_at: string | null;
        };
        Insert: {
          id?: string;
          illustrator_id: string;
          title: string;
          image_url: string;
          category?: DesignItemCategory | null;
          description?: string | null;
          share_count?: number;
          source?: ContentSource;
          album_id?: string | null;
          alt_text?: string | null;
          deleted_at?: string | null;
          published_at?: string | null;
        };
        Update: Partial<Database["public"]["Tables"]["design_items"]["Insert"]>;
        Relationships: [];
      };
      // Xem migrations/archive/20260919_add_design_albums_and_multi_upload.sql —
      // "board": name + art_style chia sẻ giữa mọi design_items cùng
      // album_id. Không có cột bí mật nào (khác design_items.share_token)
      // nên select công khai thẳng trên bảng gốc.
      design_albums: {
        Row: {
          id: string;
          illustrator_id: string;
          name: string;
          art_style: ArtStyle;
          description: string | null;
          created_at: string;
          updated_at: string;
        };
        Insert: {
          id?: string;
          illustrator_id: string;
          name: string;
          art_style: ArtStyle;
          description?: string | null;
          created_at?: string;
          updated_at?: string;
        };
        Update: Partial<Database["public"]["Tables"]["design_albums"]["Insert"]>;
        Relationships: [];
      };
      design_item_likes: {
        Row: { design_item_id: string; user_id: string; created_at: string };
        Insert: { design_item_id: string; user_id: string };
        // Không update — chỉ insert (thích) hoặc delete (bỏ thích).
        Update: never;
        Relationships: [];
      };
      // Xem migrations/archive/20260917_add_design_audio_comments.sql.
      design_comments: {
        Row: {
          id: string;
          design_item_id: string;
          user_id: string;
          content: string;
          parent_comment_id: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          design_item_id: string;
          user_id: string;
          content: string;
          parent_comment_id?: string | null;
        };
        Update: never;
        Relationships: [];
      };
      design_comment_likes: {
        Row: { comment_id: string; user_id: string; created_at: string };
        Insert: { comment_id: string; user_id: string };
        // Không update — chỉ insert (thích) hoặc delete (bỏ thích).
        Update: never;
        Relationships: [];
      };
      audio_narrations: {
        Row: {
          id: string;
          narrator_id: string;
          title: string;
          audio_url: string;
          duration_seconds: number | null;
          // Xem migrations/archive/20260901_add_audio_narration_hub_metadata.sql.
          genre: BookGenre | null;
          play_count: number;
          source: ContentSource;
          share_token: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          narrator_id: string;
          title: string;
          audio_url: string;
          duration_seconds?: number | null;
          genre?: BookGenre | null;
          play_count?: number;
          source?: ContentSource;
        };
        Update: Partial<Database["public"]["Tables"]["audio_narrations"]["Insert"]>;
        Relationships: [];
      };
      // Xem migrations/archive/20260917_add_design_audio_comments.sql.
      audio_comments: {
        Row: {
          id: string;
          audio_narration_id: string;
          user_id: string;
          content: string;
          parent_comment_id: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          audio_narration_id: string;
          user_id: string;
          content: string;
          parent_comment_id?: string | null;
        };
        Update: never;
        Relationships: [];
      };
      audio_comment_likes: {
        Row: { comment_id: string; user_id: string; created_at: string };
        Insert: { comment_id: string; user_id: string };
        // Không update — chỉ insert (thích) hoặc delete (bỏ thích).
        Update: never;
        Relationships: [];
      };
      audio_progress: {
        Row: {
          user_id: string;
          audio_narration_id: string;
          position_seconds: number;
          updated_at: string;
        };
        Insert: {
          user_id: string;
          audio_narration_id: string;
          position_seconds?: number;
          // upsert()'s ON CONFLICT DO UPDATE only touches columns present
          // in the payload — updated_at's default now() applies at insert
          // only, so callers set this explicitly on every save. See
          // src/app/api/audio/progress/route.ts.
          updated_at?: string;
        };
        Update: Partial<Database["public"]["Tables"]["audio_progress"]["Insert"]>;
        Relationships: [];
      };
      chapter_audio_links: {
        Row: {
          id: string;
          chapter_id: string;
          audio_narration_id: string;
          linked_by: string;
          linked_at: string;
        };
        Insert: {
          id?: string;
          chapter_id: string;
          audio_narration_id: string;
          linked_by: string;
        };
        // Không update — chỉ insert (gắn link) hoặc delete (gỡ link).
        Update: never;
        Relationships: [];
      };
      // --- Contest Engine (migrations/archive/20260926_add_contest_engine_core.sql).
      // Client KHÔNG ghi trực tiếp bảng nào dưới đây (quyền ghi bị REVOKE) —
      // mọi ghi qua route service-role + RPC. Insert/Update dưới đây dành cho
      // service-role.
      contests: {
        Row: {
          id: string;
          slug: string;
          title: string;
          short_description: string;
          description: string;
          key_visual_url: string | null;
          banner_url: string | null;
          status: ContestStatus;
          is_featured: boolean;
          submission_start: string;
          submission_end: string;
          voting_start: string | null;
          voting_end: string | null;
          judging_start: string | null;
          judging_end: string | null;
          result_at: string | null;
          results_published_at: string | null;
          rules_content: string;
          rules_version: string;
          prizes_summary: Record<string, unknown>[];
          // Chuẩn hoá bởi src/lib/contests/config.ts (luôn đủ khoá).
          eligibility_rules: Record<string, unknown>;
          vote_rules: Record<string, unknown>;
          scoring_config: Record<string, unknown>;
          legacy_stats: Record<string, unknown> | null;
          /** Khung chấm chính thức (Slice 2.5b) — chỉ sự kiện trong khung vào điểm chung cuộc. */
          official_scoring_start: string | null;
          official_scoring_end: string | null;
          /** Version đang dùng trong contest_scoring_configs — chỉ set_contest_scoring_config() ghi. */
          scoring_config_version: number | null;
          created_by: string | null;
          created_at: string;
          updated_at: string;
          archived_at: string | null;
        };
        Insert: {
          id?: string;
          slug: string;
          title: string;
          short_description?: string;
          description?: string;
          key_visual_url?: string | null;
          banner_url?: string | null;
          // Luôn 'draft' khi tạo (trigger contests_guard_write).
          status?: "draft";
          is_featured?: boolean;
          submission_start: string;
          submission_end: string;
          voting_start?: string | null;
          voting_end?: string | null;
          judging_start?: string | null;
          judging_end?: string | null;
          result_at?: string | null;
          results_published_at?: string | null;
          rules_content?: string;
          rules_version?: string;
          prizes_summary?: Record<string, unknown>[];
          eligibility_rules?: Record<string, unknown>;
          vote_rules?: Record<string, unknown>;
          scoring_config?: Record<string, unknown>;
          legacy_stats?: Record<string, unknown> | null;
          official_scoring_start?: string | null;
          official_scoring_end?: string | null;
          scoring_config_version?: number | null;
          created_by?: string | null;
          created_at?: string;
          updated_at?: string;
          archived_at?: string | null;
        };
        // status đổi qua transition_contest_status(); thể lệ/slug khoá khi rời draft.
        Update: Partial<Omit<Database["public"]["Tables"]["contests"]["Insert"], "status">>;
        Relationships: [];
      };
      contest_status_events: {
        Row: {
          id: string;
          contest_id: string;
          from_status: ContestStatus | null;
          to_status: ContestStatus;
          actor_id: string | null;
          reason: string | null;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_submissions: {
        Row: {
          selected_chapter_ids: string[] | null;
          id: string;
          contest_id: string;
          book_id: string;
          // Trigger ghi từ books.author_id — không bao giờ lấy từ input.
          author_id: string;
          status: ContestSubmissionStatus;
          status_reason: string | null;
          review_flags: ContestReviewFlag[];
          status_changed_by: string | null;
          status_changed_at: string;
          submitted_at: string;
          rules_version_accepted: string;
          rules_accepted_at: string;
          eligibility_result: Record<string, unknown>[];
          created_at: string;
          updated_at: string;
        };
        // Tạo qua submit_contest_entry(); đổi trạng thái qua set_contest_submission_status().
        Insert: never;
        Update: {
          review_flags?: ContestReviewFlag[];
        };
        Relationships: [];
      };
      contest_submission_events: {
        Row: {
          id: string;
          submission_id: string;
          from_status: ContestSubmissionStatus | null;
          to_status: ContestSubmissionStatus;
          actor_id: string | null;
          actor_kind: "author" | "admin" | "system";
          reason: string | null;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_votes: {
        Row: {
          id: string;
          contest_id: string;
          submission_id: string;
          user_id: string;
          created_at: string;
        };
        // Ghi qua cast_contest_vote() / retract_contest_vote().
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_awards: {
        Row: {
          id: string;
          contest_id: string;
          submission_id: string;
          award_code: string;
          award_name: string;
          award_rank: number | null;
          category: string | null;
          prize_vnd: number;
          token_vnd_rate: number | null;
          prize_tokens: number;
          prize_extras: string | null;
          payout_transaction_id: string | null;
          paid_at: string | null;
          revoked_at: string | null;
          revoked_by: string | null;
          revoked_reason: string | null;
          badge_icon_url: string | null;
          created_by: string;
          created_at: string;
        };
        Insert: {
          id?: string;
          contest_id: string;
          submission_id: string;
          award_code: string;
          award_name: string;
          award_rank?: number | null;
          category?: string | null;
          prize_vnd?: number;
          token_vnd_rate?: number | null;
          prize_tokens?: number;
          prize_extras?: string | null;
          badge_icon_url?: string | null;
          created_by: string;
          created_at?: string;
        };
        // payout_* chỉ do pay_contest_award() ghi (Slice 1.7).
        Update: {
          award_name?: string;
          award_rank?: number | null;
          category?: string | null;
          prize_vnd?: number;
          token_vnd_rate?: number | null;
          prize_tokens?: number;
          prize_extras?: string | null;
          badge_icon_url?: string | null;
          revoked_at?: string | null;
          revoked_by?: string | null;
          revoked_reason?: string | null;
        };
        Relationships: [];
      };
      // Bản chụp bài dự thi lúc đóng nhận bài (migrations/archive/20260926_add_contest_snapshots.sql).
      // Chỉ service-role; ghi bởi trigger / snapshot_contest_submissions().
      contest_submission_snapshots: {
        Row: {
          id: string;
          submission_id: string;
          contest_id: string;
          reason: "submission_closed" | "manual";
          taken_at: string;
          book_title: string;
          synopsis: string | null;
          genre: string | null;
          tags: string[];
          chapter_count: number;
          total_words: number;
          content_purged_at: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_submission_snapshot_chapters: {
        Row: {
          id: string;
          snapshot_id: string;
          chapter_id: string | null;
          order_index: number;
          title: string;
          content: string;
          word_count: number;
          content_hash: string;
          content_purged_at: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_reminders: {
        Row: {
          contest_id: string;
          user_id: string;
          created_at: string;
          notified_at: string | null;
        };
        Insert: {
          contest_id: string;
          user_id: string;
          created_at?: string;
          notified_at?: string | null;
        };
        Update: { notified_at?: string | null };
        Relationships: [];
      };
      // Slice 2.5b — chỉ service-role; ghi phiếu chấm qua RPC. Xem
      // migrations/archive/20260926_add_contest_judging.sql.
      contest_scoring_configs: {
        Row: {
          contest_id: string;
          version: number;
          /** Version bị thay thế (null = version đầu). */
          previous_version: number | null;
          /** Hình dạng: FinalScoringConfig (src/lib/contests/final-scoring/config.ts). */
          config: Record<string, unknown>;
          reason: string | null;
          created_by: string;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_judges: {
        Row: {
          contest_id: string;
          user_id: string;
          assigned_by: string;
          assigned_at: string;
          removed_at: string | null;
          removed_by: string | null;
          removed_reason: string | null;
        };
        Insert: {
          contest_id: string;
          user_id: string;
          assigned_by: string;
          assigned_at?: string;
          removed_at?: string | null;
          removed_by?: string | null;
          removed_reason?: string | null;
        };
        Update: {
          assigned_by?: string;
          assigned_at?: string;
          removed_at?: string | null;
          removed_by?: string | null;
          removed_reason?: string | null;
        };
        Relationships: [];
      };
      contest_judge_scorecards: {
        Row: {
          id: string;
          contest_id: string;
          submission_id: string;
          judge_id: string;
          status: JudgeScorecardStatus;
          /** numeric(6,2) — PostgREST trả số. */
          total: number;
          config_version: number;
          note: string | null;
          created_at: string;
          updated_at: string;
          finalized_at: string | null;
          invalidated_at: string | null;
          invalidated_by: string | null;
          invalidated_reason: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_judge_criterion_scores: {
        Row: { scorecard_id: string; criterion_code: string; score: number };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Slice 2.6a — chỉ service-role; ghi qua save_contest_score_run(). Xem
      // migrations/archive/20260926_add_final_scoring.sql.
      contest_score_runs: {
        Row: {
          id: string;
          contest_id: string;
          config_version: number;
          kind: "preview" | "final";
          window_start: string;
          window_end: string;
          input_digest: string;
          flags: Record<string, unknown>[];
          computed_by: string;
          computed_at: string;
          published_at: string | null;
          published_by: string | null;
          superseded_at: string | null;
          publish_reason: string | null;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_score_snapshots: {
        Row: {
          run_id: string;
          submission_id: string;
          rank: number;
          tied: boolean;
          submitted_at: string;
          valid_readers: number;
          reader_transformed: number;
          reader_score: number;
          reader_depth_count: number;
          aggregated_depth: number;
          adjusted_depth: number;
          depth_score: number;
          returning_readers: number;
          raw_return_rate: number;
          adjusted_return_rate: number;
          return_score: number;
          reading_quality_score: number;
          engaged_readers: number;
          raw_engagement_rate: number;
          adjusted_engagement_rate: number;
          engagement_score: number;
          valid_votes: number;
          raw_vote_rate: number;
          adjusted_vote_rate: number;
          vote_score: number;
          judge_count: number;
          judge_score: number | null;
          system_score: number;
          final_score: number;
          awards: { code: string; name: string; kind: "main" | "special" }[];
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Slice 3.2 — chỉ service-role. Xem migrations/archive/20260927_add_contest_passport.sql.
      contest_passport_reads: {
        Row: {
          user_id: string;
          contest_id: string;
          submission_id: string;
          chapter_id: string;
          read_day: string;
          hidden_gem: boolean;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_passports: {
        Row: { user_id: string; contest_id: string; completed_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Contest Engine Phase 3 (Slice 3.4) — chỉ service-role; ghi qua snapshot_contest_ranks().
      contest_rank_snapshots: {
        Row: { contest_id: string; kind: "popular" | "trending"; snapshot_day: string; submission_id: string; rank: number; created_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Nhật ký đổi quyền — chỉ service-role, ghi qua admin_set_user_role().
      // Xem migrations/archive/20260928_add_role_change_logs.sql.
      role_change_logs: {
        Row: { id: string; target_id: string; actor_id: string | null; old_role: Role; new_role: Role; created_at: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_judge_score_events: {
        Row: {
          id: string;
          scorecard_id: string;
          contest_id: string;
          actor_id: string;
          action: "save_draft" | "finalize" | "reopen" | "invalidate";
          before: Record<string, unknown> | null;
          after: Record<string, unknown> | null;
          reason: string | null;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      // Contest Engine Phase 2 (Slice 2.2) — chỉ service-role. Xem
      // migrations/archive/20260926_add_contest_scores.sql.
      contest_fraud_signals: {
        Row: {
          id: string;
          contest_id: string;
          user_id: string | null;
          submission_id: string | null;
          signal_code: string;
          severity: ContestFraudSeverity;
          evidence: Record<string, unknown>;
          status: ContestFraudStatus;
          reviewed_by: string | null;
          reviewed_at: string | null;
          review_note: string | null;
          created_at: string;
        };
        Insert: {
          id?: string;
          contest_id: string;
          user_id?: string | null;
          submission_id?: string | null;
          signal_code: string;
          severity?: ContestFraudSeverity;
          evidence?: Record<string, unknown>;
          status?: ContestFraudStatus;
          reviewed_by?: string | null;
          reviewed_at?: string | null;
          review_note?: string | null;
          created_at?: string;
        };
        Update: {
          status?: ContestFraudStatus;
          reviewed_by?: string | null;
          reviewed_at?: string | null;
          review_note?: string | null;
        };
        Relationships: [];
      };
      // Chỉ refresh_contest_scores() ghi.
      contest_submission_scores: {
        Row: {
          submission_id: string;
          contest_id: string;
          raw_votes: number;
          /** Phiếu của độc giả hợp lệ, trừ gian lận đã xác nhận (P3). */
          filtered_votes: number;
          valid_readers: number;
          readers_7d: number;
          readers_prev_7d: number;
          computed_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      contest_score_state: {
        Row: {
          contest_id: string;
          refreshed_at: string | null;
          frozen_at: string | null;
          params: Record<string, unknown>;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Views: {
      // Audio gắn với chương truyện 18+ — ẩn khỏi danh sách audio công khai.
      // Xem migrations/20261002_book_age_ratings.sql.
      adult_audio_narration_ids: {
        Row: { audio_narration_id: string };
        Relationships: [];
      };
      public_characters: {
        Row: { id: string; book_id: string; name: string; role: CharacterRole | null; trope: string | null;
          story_role: CharacterProfile["story_role"]; aliases: string | null; avatar_url: string | null;
          description: string | null; created_at: string };
        Relationships: [];
      };
      // security_invoker: chỉ thấy giải của cuộc thi đã công bố kết quả.
      contest_award_details: {
        Row: Database["public"]["Tables"]["contest_awards"]["Row"] & {
          book_id: string;
          author_id: string;
          contest_slug: string;
          contest_title: string;
        };
        Relationships: [];
      };
      author_public_profiles: {
        Row: {
          id: string;
          username: string;
          nickname: string;
          avatar_url: string | null;
          cover_image_url: string | null;
          // Xem migrations/archive/20260828_extend_author_public_profiles.sql.
          bio: string | null;
          created_at: string;
          creator_tags: CreatorTag[];
        };
        Relationships: [];
      };
      public_design_items: {
        Row: {
          id: string;
          illustrator_id: string;
          title: string;
          image_url: string;
          category: DesignItemCategory | null;
          description: string | null;
          source: ContentSource;
          share_count: number;
          created_at: string;
          album_id: string | null;
          alt_text: string | null;
          published_at: string;
        };
        Relationships: [];
      };
      // Xem migrations/archive/20260901_add_design_item_gallery_metadata.sql.
      design_item_like_counts: {
        Row: { design_item_id: string; like_count: number };
        Relationships: [];
      };
      // Xem migrations/archive/20260917_add_design_audio_comments.sql.
      design_comment_like_counts: {
        Row: { comment_id: string; like_count: number };
        Relationships: [];
      };
      audio_comment_like_counts: {
        Row: { comment_id: string; like_count: number };
        Relationships: [];
      };
      public_audio_narrations: {
        Row: {
          id: string;
          narrator_id: string;
          title: string;
          audio_url: string;
          duration_seconds: number | null;
          genre: BookGenre | null;
          play_count: number;
          source: ContentSource;
          created_at: string;
        };
        Relationships: [];
      };
      // Xem migrations/archive/20260831_add_book_read_counts_daily.sql. Ẩn danh
      // (không có user_id) — số lượt đọc mỗi sách theo từng ngày, dùng để
      // tính bảng xếp hạng tuần/tháng/quý thật ở /rankings
      // (src/lib/rankings/get-book-rankings.ts).
      book_read_counts_daily: {
        Row: {
          book_id: string;
          read_date: string;
          read_count: number;
        };
        Relationships: [];
      };
      chapter_vote_counts: {
        Row: {
          chapter_id: string;
          vote_count: number;
        };
        Relationships: [];
      };
      // migrations/20260929_add_ranking_aggregates.sql — chỉ chương đã
      // publish của sách công khai (published, chưa xoá).
      book_chapter_stats: {
        Row: {
          book_id: string;
          published_chapter_count: number;
          has_published_last_chapter: boolean;
          latest_published_chapter_at: string;
        };
        Relationships: [];
      };
    };
    Functions: {
      admin_import_bank_entries: {
        Args: { p_source: string; p_actor: string; p_entries: Omit<TreasuryBankEntryRow, "id" | "created_at" | "source" | "created_by">[] };
        Returns: number;
      };
      admin_treasury_report: { Args: { p_page?: number }; Returns: unknown };
      admin_wallet_exposure: {
        Args: { p_search?: string; p_page?: number; p_page_size?: number };
        Returns: unknown;
      };
      reserve_manuscript_import: { Args: { p_id: string; p_owner: string }; Returns: { created: boolean; job_id: string }[] };
      claim_manuscript_import: { Args: Record<string, never>; Returns: ManuscriptImportJob[] };
      finish_manuscript_import: { Args: { p_id: string; p_token: string; p_outcome: string; p_output?: string | null }; Returns: boolean };
      consume_heavy_request_limit: {
        Args: { p_subject: string; p_scope: string; p_limit: number; p_window_seconds: number };
        Returns: { allowed: boolean; retry_after_seconds: number }[];
      };
      schedule_chapter_publication: {
        Args: { p_id: string; p_book_id: string; p_chapter_ids: string[]; p_starts_at: string; p_interval_days?: number; p_price?: number | null };
        Returns: string;
      };
      cancel_chapter_publication: { Args: { p_id: string }; Returns: void };
      run_due_chapter_publications: { Args: { p_agreement_version: string }; Returns: number };
      set_chapter_characters: {
        Args: { p_chapter_id: string; p_character_ids: string[]; p_expected_character_ids?: string[] };
        Returns: string[];
      };
      review_character_appearances: {
        Args: {
          p_character_id: string; p_confirm_chapter_ids?: string[]; p_dismiss_chapter_ids?: string[]; p_reset_chapter_ids?: string[];
          p_main_book_ids?: string[]; p_cameo_book_ids?: string[]; p_dismiss_book_ids?: string[]; p_reset_book_ids?: string[];
        };
        Returns: void;
      };
      public_character_appearances: {
        Args: { p_character_id: string };
        Returns: {
          book_id: string; book_title: string; appearance: "own" | "main" | "cameo";
          chapter_id: string | null; chapter_title: string | null; order_index: number | null;
        }[];
      };
      delete_recent_character: {
        Args: { p_book_id: string; p_character_id: string };
        Returns: void;
      };
      // migrations/archive/20260926_fix_profiles_policy_recursion.sql — người gọi có
      // phải admin/super_admin không (dùng trong policy của profiles).
      current_user_is_admin: {
        Args: Record<string, never>;
        Returns: boolean;
      };
      // --- Contest Engine (migrations/archive/20260926_add_contest_engine_core.sql).
      // Lỗi nghiệp vụ trả qua `hint` của PostgrestError (vd 'already_submitted').
      contest_word_count: {
        Args: { p: string | null };
        Returns: number;
      };
      get_books_contest_stats: {
        Args: { p_book_ids: string[] };
        Returns: {
          book_id: string;
          published_chapter_count: number;
          total_words: number;
          priced_chapter_count: number;
        }[];
      };
      book_has_active_contest_entry: {
        Args: { p_book_id: string };
        Returns: boolean;
      };
      book_has_active_exclusive_contest_entry: {
        Args: { p_book_id: string };
        Returns: boolean;
      };
      admin_set_book_exclusive: {
        Args: { p_book_id: string; p_admin_id: string; p_exclusive: boolean; p_reason: string };
        Returns: Database["public"]["Tables"]["books"]["Row"];
      };
      admin_set_book_age_rating: {
        Args: {
          p_book_id: string;
          p_admin_id: string;
          p_rating: "all" | "16" | "18";
          p_warnings: string[];
          p_reason: string;
          p_lock: boolean;
        };
        Returns: Database["public"]["Tables"]["books"]["Row"];
      };
      // Chỉ service_role — đủ 18 tuổi theo năm sinh trên CCCD đã xác thực.
      is_age_verified_adult: {
        Args: { p_user_id: string };
        Returns: boolean;
      };
      // Cho chính người gọi (auth.uid()) — dùng trong RLS chapters.
      viewer_can_read_adult: {
        Args: Record<string, never>;
        Returns: boolean;
      };
      open_due_contest: {
        Args: { p_contest_id: string };
        Returns: Database["public"]["Tables"]["contests"]["Row"][];
      };
      transition_contest_status: {
        Args: { p_contest_id: string; p_to: ContestStatus; p_actor_id: string | null; p_reason?: string | null };
        Returns: Database["public"]["Tables"]["contests"]["Row"];
      };
      submit_contest_entry: {
        Args: {
          p_chapter_ids?: string[];
          p_contest_id: string;
          p_book_id: string;
          p_user_id: string;
          p_rules_version: string;
          p_eligibility_result: Record<string, unknown>[];
        };
        Returns: Database["public"]["Tables"]["contest_submissions"]["Row"];
      };
      set_contest_submission_status: {
        Args: {
          p_submission_id: string;
          p_to: ContestSubmissionStatus;
          p_actor_id: string | null;
          p_actor_kind: "author" | "admin" | "system";
          p_reason?: string | null;
        };
        Returns: Database["public"]["Tables"]["contest_submissions"]["Row"];
      };
      cast_contest_vote: {
        Args: { p_user_id: string; p_submission_id: string };
        Returns: Database["public"]["Tables"]["contest_votes"]["Row"];
      };
      retract_contest_vote: {
        Args: { p_user_id: string; p_submission_id: string };
        Returns: boolean;
      };
      refresh_contest_scores: {
        Args: { p_contest_id: string; p_force?: boolean; p_freeze?: boolean };
        Returns: Database["public"]["Tables"]["contest_score_state"]["Row"];
      };
      get_contest_score_ranking: {
        Args: {
          p_contest_id: string;
          p_kind: "popular" | "trending";
          p_limit: number;
          p_after_rank?: number | null;
          p_after_submitted_at?: string | null;
          p_after_id?: string | null;
        };
        Returns: {
          submission_id: string;
          book_id: string;
          author_id: string;
          value: number;
          submitted_at: string;
          rank: number;
          tied: boolean;
        }[];
      };
      get_contest_signal_feed: {
        Args: { p_contest_id: string; p_kind: "attention" | "trending"; p_limit: number };
        Returns: {
          submission_id: string;
          book_id: string;
          valid_readers: number;
          readers_7d: number;
          readers_prev_7d: number;
        }[];
      };
      get_contest_hidden_gem_pools: {
        Args: { p_contest_id: string; p_seed: string; p_max_readers: number; p_pool_limit: number };
        Returns: { submission_id: string; book_id: string; pool: "low_readers" | "low_views" }[];
      };
      detect_contest_fraud_signals: {
        Args: {
          p_contest_id: string;
          p_rapid_votes: number;
          p_rapid_minutes: number;
          p_new_account_grace_days: number;
          p_new_account_votes: number;
        };
        Returns: number;
      };
      review_contest_fraud_signal: {
        Args: { p_signal_id: string; p_admin_id: string; p_status: ContestFraudStatus; p_note: string | null };
        Returns: Database["public"]["Tables"]["contest_fraud_signals"]["Row"];
      };
      // jsonb — hình dạng ở ContestEntryStatsRaw (src/lib/contests/stats-service.ts).
      get_contest_entry_stats: {
        Args: { p_submission_id: string };
        Returns: unknown;
      };
      set_contest_scoring_config: {
        Args: { p_contest_id: string; p_admin_id: string; p_config: Record<string, unknown>; p_reason: string | null };
        Returns: number;
      };
      save_judge_scorecard: {
        Args: {
          p_contest_id: string;
          p_submission_id: string;
          p_judge_id: string;
          p_scores: Record<string, number>;
          p_note: string | null;
          p_finalize: boolean;
        };
        Returns: Database["public"]["Tables"]["contest_judge_scorecards"]["Row"];
      };
      review_judge_scorecard: {
        Args: { p_scorecard_id: string; p_admin_id: string; p_action: "reopen" | "invalidate"; p_reason: string };
        Returns: Database["public"]["Tables"]["contest_judge_scorecards"]["Row"];
      };
      get_contest_scoring_metrics: {
        Args: { p_contest_id: string };
        Returns: {
          submission_id: string;
          submitted_at: string;
          has_snapshot: boolean;
          valid_readers: number;
          reader_depths: number[];
          returning_readers: number;
          engaged_readers: number;
          valid_votes: number;
          /** numeric[] — PostgREST có thể trả chuỗi; engine service ép Number. */
          judge_totals: (number | string)[];
          active_judges: number;
        }[];
      };
      save_contest_score_run: {
        Args: { p_contest_id: string; p_admin_id: string; p_run: Record<string, unknown> };
        Returns: string;
      };
      publish_contest_score_run: {
        Args: { p_run_id: string; p_admin_id: string; p_reason: string | null };
        Returns: Database["public"]["Tables"]["contest_score_runs"]["Row"];
      };
      add_event_quest_slot: {
        Args: { p_user_id: string; p_pool_date: string; p_template_id: string; p_contest_id: string };
        Returns: Database["public"]["Tables"]["user_quest_pool"]["Row"];
      };
      reset_event_quest_slot: {
        Args: { p_user_id: string; p_pool_date: string; p_replacement_template_id: string; p_max_rerolls: number };
        Returns: Database["public"]["Tables"]["user_quest_pool"]["Row"];
      };
      record_contest_activity: {
        Args: { p_user_id: string; p_event: ContestActivityEvent; p_book_id: string; p_chapter_id?: string | null };
        Returns: boolean;
      };
      snapshot_contest_ranks: {
        Args: { p_contest_id: string; p_day?: string | null };
        /** Số dòng đã chụp (0 nếu ngoài giai đoạn hoặc ngày đó đã chụp). */
        Returns: number;
      };
      admin_set_user_role: {
        Args: { p_actor_id: string; p_target_id: string; p_role: Role };
        /** Role sau khi đổi. Lỗi hint: actor_not_super_admin, self_demotion, target_not_found. */
        Returns: Role;
      };
      contest_passport_state: {
        Args: { p_user_id: string; p_contest_id: string; p_record_completion?: boolean };
        /** { milestones: [{ code, progress, target }], completed_at } — src/lib/contests/passport-service.ts. */
        Returns: unknown;
      };
      get_contest_ranking: {
        Args: {
          p_contest_id: string;
          p_limit: number;
          p_after_rank?: number | null;
          p_after_submitted_at?: string | null;
          p_after_id?: string | null;
        };
        Returns: {
          submission_id: string;
          book_id: string;
          author_id: string;
          value: number;
          submitted_at: string;
          rank: number;
          tied: boolean;
        }[];
      };
      get_contest_entries: {
        Args: {
          p_contest_id: string | null;
          p_sort: "new" | "discover" | "az";
          p_seed: string | null;
          p_genre: string | null;
          p_limit: number;
          p_after_key?: string | null;
          p_after_id?: string | null;
          p_viewer_id?: string | null;
        };
        Returns: {
          submission_id: string;
          contest_id: string;
          book_id: string;
          author_id: string;
          status: ContestSubmissionStatus;
          submitted_at: string;
          sort_key: string;
          viewer_has_voted: boolean;
          viewer_completed_chapter: boolean;
        }[];
      };
      get_contest_summaries: {
        Args: { p_contest_ids: string[] };
        Returns: { contest_id: string; entry_count: number; author_count: number }[];
      };
      snapshot_contest_submissions: {
        Args: { p_contest_id: string };
        Returns: number;
      };
      purge_contest_snapshots: {
        Args: { p_book_ids: string[]; p_chapter_ids: string[] };
        Returns: number;
      };
      record_reading_heartbeat: {
        Args: {
          p_user_id: string;
          p_session_id: string | null;
          p_chapter_id: string;
          p_paragraph: number;
          p_source: ReadingSource | null;
        };
        Returns: { session_id: string; active_seconds: number }[];
      };
      pay_contest_award: {
        Args: { p_award_id: string; p_admin_id: string };
        Returns: Database["public"]["Tables"]["contest_awards"]["Row"];
      };
      add_contest_review_flag: {
        Args: {
          p_submission_id: string;
          p_admin_id: string | null;
          p_code: string;
          p_message: string;
          p_fix_by: string | null;
          p_visible_to_author?: boolean;
        };
        Returns: Database["public"]["Tables"]["contest_submissions"]["Row"];
      };
      resolve_contest_review_flag: {
        Args: {
          p_submission_id: string;
          p_flag_id: string;
          p_admin_id: string | null;
          p_resolution: "fixed" | "dismissed" | "escalated";
        };
        Returns: Database["public"]["Tables"]["contest_submissions"]["Row"];
      };
      // migrations/archive/20260916_add_realtime_signup_checks.sql
      is_email_registered: {
        Args: { p_email: string };
        Returns: boolean;
      };
      // migrations/archive/20260916_add_unconfirmed_registration_purge.sql
      find_stale_unconfirmed_user_ids: {
        Args: { p_cutoff: string; p_limit?: number | null };
        Returns: string[];
      };
      increment_book_view_count: {
        Args: { p_book_id: string };
        Returns: void;
      };
      // Xem migrations/archive/20260901_add_design_item_gallery_metadata.sql /
      // migrations/archive/20260901_add_audio_narration_hub_metadata.sql.
      increment_design_item_share_count: {
        Args: { p_design_item_id: string };
        Returns: void;
      };
      increment_audio_play_count: {
        Args: { p_audio_narration_id: string };
        Returns: void;
      };
      apply_transaction: {
        Args: {
          p_user_id: string;
          p_type: TransactionType;
          p_amount: number;
          p_reference_type?: string | null;
          p_reference_id?: string | null;
          p_penalty_percent?: number | null;
          // Added by wallet_ledger_extension.sql — all optional/defaulted,
          // existing call sites (register, penalty route, claim_daily_task)
          // omit them and keep working unchanged.
          p_status?: TransactionStatus | null;
          p_available_at?: string | null;
          p_related_transaction_id?: string | null;
        };
        Returns: Database["public"]["Tables"]["transactions"]["Row"];
      };
      settle_pending_transaction: {
        Args: { p_transaction_id: string };
        Returns: Database["public"]["Tables"]["transactions"]["Row"] | null;
      };
      settle_due_pending_transactions: {
        Args: { p_limit?: number | null };
        Returns: Database["public"]["Tables"]["transactions"]["Row"][];
      };
      create_withdrawal_request: {
        Args: {
          p_user_id: string;
          p_amount_tokens: number;
          p_amount_vnd: number;
          p_bank_account_number: string;
          p_bank_account_name: string;
          p_bank_code: string;
        };
        Returns: Database["public"]["Tables"]["withdrawal_requests"]["Row"];
      };
      mark_withdrawal_result: {
        Args: {
          p_request_id: string;
          p_success: boolean;
          p_gateway_ref?: string | null;
          p_failure_reason?: string | null;
        };
        Returns: Database["public"]["Tables"]["withdrawal_requests"]["Row"];
      };
      create_purchase: {
        Args: {
          p_buyer_id: string;
          p_author_id: string;
          p_chapter_id: string;
          p_amount: number;
          p_author_share: number;
          p_platform_share: number;
          p_hold_days: number;
        };
        Returns: Database["public"]["Tables"]["purchase_transactions"]["Row"];
      };
      grant_platform_bonus: {
        Args: {
          p_admin_id: string;
          p_recipient_id: string;
          p_amount: number;
          p_reason: string;
        };
        Returns: Database["public"]["Tables"]["transactions"]["Row"];
      };
      increment_task_progress: {
        Args: { p_user_id: string; p_task_code: string; p_amount?: number };
        Returns: Database["public"]["Tables"]["user_daily_tasks"]["Row"];
      };
      // Ghi đè progress (không cộng dồn) — dùng cho nhiệm vụ mà tiến trình
      // thật ra là 1 trạng thái ngoài (streak). Xem
      // migrations/archive/20260918_add_streak_quests_and_time_windows.sql.
      set_task_progress: {
        Args: { p_user_id: string; p_task_code: string; p_progress: number };
        Returns: Database["public"]["Tables"]["user_daily_tasks"]["Row"];
      };
      claim_daily_task: {
        Args: { p_user_id: string; p_task_id: string };
        Returns: Database["public"]["Tables"]["transactions"]["Row"];
      };
      // migrations/20260929_add_ranking_aggregates.sql
      book_read_counts_between: {
        Args: { p_from: string; p_to: string };
        Returns: { book_id: string; read_count: number }[];
      };
      recommend_books: {
        Args: { p_user_id: string; p_limit?: number };
        Returns: Database["public"]["Tables"]["books"]["Row"][];
      };
      link_audio_to_chapter: {
        Args: { p_chapter_id: string; p_audio_narration_id: string; p_share_token: string };
        Returns: Database["public"]["Tables"]["chapter_audio_links"]["Row"];
      };
      // migrations/archive/20260925_add_chapter_delete_and_reorder.sql
      reorder_book_chapters: {
        Args: { p_book_id: string; p_chapter_ids: string[] };
        Returns: void;
      };
      link_cover_to_book: {
        Args: { p_book_id: string; p_design_item_id: string; p_share_token: string };
        Returns: Database["public"]["Tables"]["books"]["Row"];
      };
      regenerate_audio_share_token: {
        Args: { p_audio_narration_id: string };
        Returns: string;
      };
      regenerate_design_share_token: {
        Args: { p_design_item_id: string };
        Returns: string;
      };
      complete_hidden_quest: {
        Args: { p_user_id: string; p_hidden_quest_id: string };
        Returns: Database["public"]["Tables"]["transactions"]["Row"];
      };
      claim_streak_milestone: {
        Args: { p_user_id: string; p_streak_milestone_id: string };
        Returns: Database["public"]["Tables"]["transactions"]["Row"];
      };
      sync_reading_streak: {
        Args: { p_user_id: string; p_activity_date?: string };
        Returns: Database["public"]["Tables"]["profiles"]["Row"];
      };
      // Dedupe theo (user_id, chapter_id, ngày server) — trả null nếu đã
      // ghi hôm nay. Xem migrations/archive/20260917_add_reading_event_log.sql.
      record_chapter_read: {
        Args: { p_user_id: string; p_book_id: string; p_chapter_id: string };
        Returns: Database["public"]["Tables"]["reading_history"]["Row"] | null;
      };
      rescue_streak_with_tokens: {
        Args: { p_user_id: string; p_token_cost: number };
        Returns: Database["public"]["Tables"]["profiles"]["Row"];
      };
      create_quest_pool_for_today: {
        Args: { p_user_id: string; p_pool_date: string; p_task_template_ids: string[] };
        Returns: Database["public"]["Tables"]["user_quest_pool"]["Row"][];
      };
      reset_quest_pool_slot: {
        Args: {
          p_user_id: string;
          p_pool_date: string;
          p_task_template_id: string;
          p_replacement_template_id: string;
          p_max_resets_per_day: number;
        };
        Returns: Database["public"]["Tables"]["user_quest_pool"]["Row"];
      };
      // Lazy-pull: cấp (+ thưởng nếu có) mọi achievement_templates
      // metric-based mà user vừa đủ điều kiện. Xem
      // migrations/archive/20260908_add_achievements.sql.
      sync_user_achievements: {
        Args: { p_user_id: string };
        Returns: Database["public"]["Tables"]["user_achievements"]["Row"][];
      };
      // Hệ thống giao dịch commission — xem
      // migrations/archive/20260901_add_order_system_core.sql (nguồn sự thật cho
      // thân hàm, không lặp lại logic ở đây).
      create_order: {
        Args: {
          p_buyer_id: string;
          p_seller_id: string;
          p_listing_id: string;
          p_price: number;
          p_deposit_pct: number;
          p_revisions_max: number;
          p_tos_snapshot: Record<string, unknown>;
        };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      set_order_scope: {
        Args: {
          p_order_id: string;
          p_actor_id: string;
          p_usage_scope: string;
          p_scope_note?: string | null;
        };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      set_order_brief: {
        Args: { p_order_id: string; p_actor_id: string; p_brief: string };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      confirm_order_brief: {
        Args: { p_order_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      record_order_payment: {
        Args: { p_order_id: string; p_actor_id: string; p_amount: number };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      submit_order_draft: {
        Args: { p_order_id: string; p_actor_id: string; p_asset: Record<string, unknown> };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      approve_order_draft: {
        Args: { p_order_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      request_order_revision: {
        Args: { p_order_id: string; p_actor_id: string; p_note?: string | null };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      deliver_order: {
        Args: { p_order_id: string; p_actor_id: string; p_asset?: Record<string, unknown> | null };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      confirm_order_received: {
        Args: {
          p_order_id: string;
          p_actor_id?: string | null;
          p_is_system?: boolean | null;
          p_hold_days?: number | null;
        };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      attach_order_book: {
        Args: { p_order_id: string; p_actor_id: string; p_book_id: string };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      request_order_file: {
        Args: { p_order_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["order_file_requests"]["Row"];
      };
      resolve_order_file_request: {
        Args: { p_request_id: string; p_actor_id: string; p_agree: boolean };
        Returns: Database["public"]["Tables"]["order_file_requests"]["Row"];
      };
      calculate_refund: {
        Args: { p_order_id: string; p_cancelled_by: "buyer" | "seller" };
        Returns: {
          stage: string | null;
          pct: number;
          refund_amount: number;
          seller_amount: number;
          cancelled_by: string;
          // true = số này lấy từ bảng % sàn của Nền tảng (seller chưa tự
          // khai đủ cho mốc/vai trò này) — xem
          // migrations/archive/20260901_add_order_refund_minimum_table.sql.
          used_platform_minimum: boolean;
        };
      };
      request_order_cancel: {
        Args: { p_order_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["order_cancel_requests"]["Row"];
      };
      resolve_order_cancel_request: {
        Args: { p_request_id: string; p_actor_id: string; p_agree: boolean };
        Returns: Database["public"]["Tables"]["orders"]["Row"];
      };
      record_order_reminder: {
        Args: { p_order_id: string; p_actor_id: string; p_target_user_id: string };
        Returns: Database["public"]["Tables"]["order_events"]["Row"];
      };
      record_lost_contact_report: {
        Args: { p_order_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["order_events"]["Row"];
      };
      initiate_author_name_agreement: {
        Args: {
          p_order_id: string;
          p_actor_id: string;
          p_choice: "customer_name" | "co_authorship";
          p_ghostwriter_sample_visible?: boolean | null;
          p_customer_profile_visible?: boolean | null;
        };
        Returns: Database["public"]["Tables"]["author_name_agreements"]["Row"];
      };
      confirm_author_name_agreement: {
        Args: { p_agreement_id: string; p_actor_id: string };
        Returns: Database["public"]["Tables"]["author_name_agreements"]["Row"];
      };
      recalculate_trust_score: {
        Args: { p_user_id: string };
        Returns: Database["public"]["Tables"]["profiles"]["Row"];
      };
      open_dispute: {
        Args: { p_order_id: string; p_reporter_id: string; p_reason_category: string; p_description: string };
        Returns: Database["public"]["Tables"]["disputes"]["Row"];
      };
      resolve_dispute: {
        Args: {
          p_dispute_id: string;
          p_admin_id: string;
          p_resolution_note: string;
          p_at_fault_user_id?: string | null;
          p_resume_status?: OrderStatus | null;
          p_refund_amount?: number | null;
        };
        Returns: Database["public"]["Tables"]["disputes"]["Row"];
      };
    };
  };
};
