-- =======================================================================
-- docs/supabase/schema.sql — FILE SINH TỰ ĐỘNG. ĐỪNG sửa tay — sửa file
-- trong migrations/baseline/ rồi chạy `npm run build-schema`.
--
-- Ghép nguyên văn migrations/baseline/*.sql theo thứ tự tên file (mỗi file
-- 1 domain, có header riêng liệt kê đối tượng + phụ thuộc). Chạy từ trên
-- xuống trên 1 project Supabase MỚI, TRỐNG sẽ dựng lại toàn bộ schema +
-- seed data. KHÔNG chạy trên production — xem migrations/baseline/README.md.
-- =======================================================================

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/01_extensions_and_accounts.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 01 — Extension + tài khoản  (01_extensions_and_accounts.sql)
-- =======================================================================
-- Phạm vi: Extension (vector, pgcrypto), enum vai trò/tag sáng tác,
-- profiles + view công khai, xác minh CCCD (identity_verifications + bucket
-- identity-documents), bucket avatars, chặn đổi role/cccd_verified trái
-- phép, kiểm tra đăng ký realtime, dọn đăng ký chưa xác nhận, nhật ký đổi
-- quyền (role_change_logs) + admin_set_user_role().
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     profiles, identity_verifications, role_change_logs
--   View:
--     author_public_profiles
--   Hàm:
--     current_user_is_admin, is_email_registered,
--     find_stale_unconfirmed_user_ids, enforce_role_change_authority,
--     enforce_cccd_verified_authority, admin_set_user_role
--   Kiểu (enum):
--     user_role, creator_tag, verification_status
--   Storage bucket:
--     identity-documents, avatars
--
-- Gộp từ migration (migrations/archive/):
--   20260826_add_profile_bank_info.sql, 20260827_add_profile_bio.sql,
--   20260827_restrict_profiles_column_grants.sql,
--   20260828_add_profile_cover_image.sql,
--   20260828_extend_author_public_profiles.sql,
--   20260829_add_author_contract_fields.sql,
--   20260901_add_blogger_creator_tag.sql,
--   20260914_raise_avatar_cover_size_limit.sql,
--   20260916_add_realtime_signup_checks.sql,
--   20260916_add_unconfirmed_registration_purge.sql,
--   20260926_fix_profiles_policy_recursion.sql,
--   20260928_add_role_change_logs.sql,
--   20261215_profiles_sessions_valid_after.sql
--
-- Phụ thuộc (phải chạy trước): không có
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- Vịnh — starter Supabase schema.
--
-- Scope: covers accounts/roles, identity verification (CCCD upload),
-- a minimal books/chapters model, token wallet + transaction history,
-- daily tasks, vector-based book recommendations, author follows, 1-1
-- direct messages, and the connect directory (all real now — the
-- directory's "Truyện chữ"/"Audio"/"Design" sections read
-- books/public_audio_narrations/public_design_items by real author id;
-- see author_follows/direct_messages/author_public_profiles). /rankings'
-- "Truyện chữ" tab is real too now (src/lib/rankings/get-book-rankings.ts):
-- week/month/quarter (+ ▲/▼ vs the equal-length window before it) come
-- from book_read_counts_daily, a day-bucketed public aggregate over
-- reading_history (see that view's comment, and
-- migrations/archive/20260831_add_book_read_counts_daily.sql); the all-time board
-- still ranks by books.view_count directly. /audio and /thiet-ke are real
-- now too (src/lib/audio/get-audio-catalog.ts,
-- src/lib/design/get-design-gallery.ts) — design_items grew
-- category/description/share_count + a design_item_likes table
-- (migrations/archive/20260901_add_design_item_gallery_metadata.sql),
-- audio_narrations grew genre/play_count + an audio_progress table for
-- real "Nghe tiếp"/"Audio đang nghe" state
-- (migrations/archive/20260901_add_audio_narration_hub_metadata.sql), and both
-- gained independent-upload routes (/thiet-ke/new, /audio/new) since
-- neither table ever got a row outside the book-cover/story_upload flow
-- before that. Still NOT modeled: blog — src/lib/blog.ts and /rankings'
-- "Audio"/"Blog" tabs (src/lib/rankings-data.ts) remain mock data, and the
-- connect directory's "Blog" section stays removed from the UI rather than
-- shown with fabricated numbers (src/components/connect/connect-directory.tsx);
-- add a blog_posts table the same way as you wire that section up for
-- real.
--
-- Run with: supabase db push  (or paste into the SQL editor)

-- Bật extension pgvector (Database → Extensions, hoặc chạy lệnh dưới nếu
-- role của bạn có quyền).
create extension if not exists vector;

-- Trên Supabase, pgcrypto thường được cài vào schema "extensions" (không
-- phải "public") — nên mọi lời gọi gen_random_bytes() bên dưới đều chỉ
-- rõ extensions.gen_random_bytes(...), tránh lỗi "function does not exist"
-- nếu search_path không tình cờ bao gồm schema đó.
create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- 1. Roles & profiles
-- ---------------------------------------------------------------------
-- Mirrors src/lib/auth.ts's Role type. "author" is new — the current
-- frontend only distinguishes reader/admin (see auth.ts); add it once you
-- Mirrors src/lib/auth.ts's Role type — cập nhật lại 3 cấp:
--   'user'        — mặc định cho mọi người mới đăng ký. Tác giả, họa sĩ,
--                    diễn viên lồng tiếng KHÔNG phải role riêng — đó chỉ
--                    là tag mô tả (cột creator_tags bên dưới), ai cũng tự
--                    gắn được cho mình, không cần ai duyệt, vì tag không
--                    mang quyền hạn gì (khác hẳn role).
--   'admin'        — quản trị nội dung/người dùng hàng ngày.
--   'super_admin'  — mọi quyền của admin, CỘNG THÊM quyền duy nhất được
--                    đổi role của bất kỳ ai (kể cả phong thêm admin khác).
--                    Không có super_admin, hệ thống rơi vào tình huống
--                    admin có thể tự phong admin khác vô hạn — xem trigger
--                    ở phần 5.
create type public.user_role as enum ('user', 'admin', 'super_admin');

-- Tag mô tả vai trò sáng tác — KHÔNG phải quyền hạn hệ thống, giống hệt
-- tag thể loại truyện: tự gắn, gắn nhiều cái cùng lúc, không ảnh hưởng gì
-- tới RLS hay quyền truy cập. Một user có thể vừa là tác giả vừa là diễn
-- viên lồng tiếng cùng lúc — mảng cho phép nhiều giá trị.
-- 'blogger' thêm bởi migrations/archive/20260901_add_blogger_creator_tag.sql — mục
-- "Blog" ở Kết nối vẫn CHƯA làm (chưa có bảng blog_posts thật, xem ghi
-- chú đầu file); tag này chỉ để lọc, không kéo theo mục tác phẩm nào.
create type public.creator_tag as enum ('author', 'illustrator', 'narrator', 'blogger');

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text unique not null,
  nickname text not null,
  avatar_url text, -- công khai — path trong bucket "avatars" (thêm ở phần 4) hoặc URL ngoài
  -- Ảnh bìa trang cá nhân/tác giả — cùng bucket "avatars", khác filename
  -- prefix ("cover-" thay vì "avatar-"), cùng folder-per-user nên RLS sẵn
  -- có không cần sửa. Xem migrations/archive/20260828_add_profile_cover_image.sql.
  cover_image_url text,
  role public.user_role not null default 'user',
  creator_tags public.creator_tag[] not null default '{}',
  real_name text,
  phone text,
  -- migrations/archive/20260829_add_author_contract_fields.sql — dùng để tự điền
  -- "BÊN A" trong Hợp đồng khai thác tác phẩm độc quyền (xem
  -- src/lib/legal/registry.ts) mà không cần tác giả gõ tay lại.
  date_of_birth date,
  address text,
  cccd_verified boolean not null default false,
  created_at timestamptz not null default now(),
  -- Mô tả bản thân + mốc lần đổi nickname gần nhất (tab "Thông tin cá nhân",
  -- src/components/profile/edit-profile-tab.tsx) — nickname_updated_at chỉ
  -- dùng để enforce cooldown 30 ngày ở tầng ứng dụng
  -- (src/app/api/profile/me/route.ts), không phải cột hiển thị. Khai báo
  -- ngay trong CREATE TABLE (không ALTER ở phần 6 như trước) vì view
  -- author_public_profiles ngay bên dưới đọc cột bio.
  bio text,
  nickname_updated_at timestamptz,
  -- Mốc thu hồi cookie vinh_session (đặt khi đặt lại mật khẩu) — cookie ký
  -- trước mốc này bị từ chối, xem isSessionRevoked() ở src/lib/session.ts.
  -- Chỉ server (service-role) ghi; authenticated đã bị revoke update profiles.
  -- Gộp từ migrations/20261215_profiles_sessions_valid_after.sql.
  sessions_valid_after timestamptz
);

alter table public.profiles enable row level security;

-- Kiểm quyền admin cho policy của profiles. SECURITY DEFINER (bỏ qua RLS) —
-- nếu policy tự subquery trên profiles, Postgres báo 42P17 "infinite
-- recursion detected in policy for relation profiles" cho mọi role chịu RLS,
-- kể cả gián tiếp qua policy bảng khác. Không nhận tham số: chỉ trả lời về
-- chính người gọi. Xem migrations/archive/20260926_fix_profiles_policy_recursion.sql.
create or replace function public.current_user_is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role in ('admin', 'super_admin')
  );
$$;

revoke execute on function public.current_user_is_admin() from public;
grant execute on function public.current_user_is_admin() to anon, authenticated, service_role;

create policy "profiles are readable by their owner and admins"
  on public.profiles for select
  using (auth.uid() = id or public.current_user_is_admin());

create policy "users can update their own profile (not their own role)"
  on public.profiles for update
  using (auth.uid() = id)
  with check (auth.uid() = id);
  -- creator_tags sửa thoải mái qua policy này (không mang quyền hạn gì).
  -- role thì KHÔNG — dù policy này về lý thuyết cho sửa mọi cột của hàng
  -- mình, cột role bị chặn riêng bằng trigger ở phần 5 (RLS không diễn tả
  -- được "cho sửa cột này, cấm sửa cột kia" trong cùng 1 policy).

-- Chặn dứt điểm ở tầng GRANT — policy trên chỉ kiểm được AI được sửa
-- hàng, không kiểm được cột nào. Toàn bộ write vào profiles trong code
-- hiện tại đều qua server route dùng service-role client (bypass GRANT/RLS
-- hoàn toàn) nên không cần re-grant cột nào cho authenticated — nếu sau
-- này có route thật cần client tự update 1 cột, thêm GRANT UPDATE (cột đó)
-- lúc đó. Xem migrations/archive/20260827_restrict_profiles_column_grants.sql.
revoke update on public.profiles from authenticated, anon;

-- A separate public-facing view for author pages / by-lines, so the app
-- never needs to select from `profiles` directly for anything visitor-facing
-- (keeps phone/real_name/cccd_verified out of reach by construction).
-- Không lọc theo role — mọi user (kể cả role='user' thường, có gắn tag
-- creator_tags hay không) đều cần username/nickname/avatar hiện công khai.
create view public.author_public_profiles as
  select id, username, nickname, avatar_url, cover_image_url, bio, created_at, creator_tags
  from public.profiles;

-- ---------------------------------------------------------------------
-- 2. Identity verification (CCCD)
-- ---------------------------------------------------------------------
-- Deliberately NOT part of `profiles`. This table holds the sensitive
-- fields — keeping them separate means the much-more-frequently-queried
-- `profiles` table (used for every by-line, comment, session check) never
-- has sensitive columns to accidentally over-select.
--
-- cccd_number: store only if you have a real compliance reason to keep it
-- queryable (e.g. matching against a registry). Prefer hashing it
-- (e.g. hmac with a server-only pepper) over storing it in the clear —
-- swap the column for `cccd_number_hash text` if you don't need the raw
-- value after verification.
--
-- cccd_front_path / cccd_back_path: paths into a PRIVATE storage bucket
-- (see section 4), never a public one. The app should only ever generate
-- short-lived signed URLs for these, server-side, for an admin reviewing
-- a dispute — never expose them to the reading/browsing UI.
create type public.verification_status as enum ('pending', 'approved', 'rejected');

-- status mặc định 'pending', nhưng route server (register/route.ts,
-- api/profile/identity/route.ts) chủ động insert 'approved' ngay khi OCR
-- khớp ảnh với số CCCD nhập — xác minh tự động, KHÔNG có màn hình admin
-- duyệt tay ở bản này (reviewed_by/reviewed_at để null cho các dòng đó,
-- vì không có người duyệt). Cột status vẫn giữ nguyên 3 giá trị để dễ
-- thêm luồng admin duyệt tay sau này nếu cần (set 'pending' thay vì
-- 'approved' lúc insert, rồi admin tự đổi qua policy "admins can view and
-- review all verifications" bên dưới).
-- migrations/archive/20260916_add_realtime_signup_checks.sql — partial unique index
-- (định nghĩa ngay dưới bảng, sau CREATE TABLE) chặn 1 số CCCD dùng cho
-- nhiều tài khoản. Bỏ qua status = 'rejected' để 1 lượt bị admin từ chối
-- không khoá vĩnh viễn số đó — vẫn nộp lại được sau.
create table public.identity_verifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  cccd_number text not null,
  -- migrations/archive/20260829_add_author_contract_fields.sql — "cấp ngày" trong
  -- Hợp đồng khai thác tác phẩm độc quyền, gắn cùng lúc xác minh CCCD.
  cccd_issued_at date,
  cccd_front_path text not null,
  cccd_back_path text not null,
  status public.verification_status not null default 'pending',
  reviewed_by uuid references auth.users (id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.identity_verifications enable row level security;

create policy "users can view their own verification status"
  on public.identity_verifications for select
  using (auth.uid() = user_id);

create policy "users can submit their own verification"
  on public.identity_verifications for insert
  with check (auth.uid() = user_id);

create policy "admins can view and review all verifications"
  on public.identity_verifications for all
  using (exists (
    select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')
  ));

create unique index if not exists identity_verifications_cccd_number_active_idx
  on public.identity_verifications (cccd_number)
  where status <> 'rejected';

-- migrations/archive/20260916_add_realtime_signup_checks.sql — email đã có tài
-- khoản (đã xác nhận) hay chưa, dùng cho check real-time ở form đăng ký
-- (src/app/api/auth/check-availability/route.ts) trước khi gọi
-- supabase.auth.signUp() thật. auth.users không được PostgREST expose qua
-- schema "public" nên cần SECURITY DEFINER đọc thẳng auth.users rồi chỉ trả
-- về đúng 1 boolean — không lộ thêm thông tin nào khác của tài khoản đó.
create or replace function public.is_email_registered(p_email text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1 from auth.users
    where lower(email) = lower(p_email)
      and email_confirmed_at is not null
  );
$$;

revoke all on function public.is_email_registered(text) from public;
-- Chỉ gọi từ server (service-role client) — không cần grant cho
-- anon/authenticated.
grant execute on function public.is_email_registered(text) to service_role;

-- migrations/archive/20260916_add_unconfirmed_registration_purge.sql — id các tài
-- khoản bỏ ngang đăng ký, chưa bao giờ xác nhận email, để cron
-- src/app/api/auth/cron/purge-unconfirmed-registrations xoá — không dọn thì
-- username/CCCD của những tài khoản đó khoá vĩnh viễn (xem precheck trong
-- src/app/api/auth/register/route.ts).
create or replace function public.find_stale_unconfirmed_user_ids(
  p_cutoff timestamptz,
  p_limit integer default 500
)
returns setof uuid
language sql
security definer
set search_path = public
as $$
  select id from auth.users
  where email_confirmed_at is null
    and created_at < p_cutoff
  order by created_at
  limit p_limit;
$$;

revoke all on function public.find_stale_unconfirmed_user_ids(timestamptz, integer) from public;
grant execute on function public.find_stale_unconfirmed_user_ids(timestamptz, integer) to service_role;
-- Data-retention note (Nghị định 13/2023/NĐ-CP): define how long a
-- rejected/expired verification's CCCD images are kept, then enforce it
-- with a scheduled job (Supabase Cron + Edge Function) that deletes the
-- storage objects and nulls out cccd_number for rows past that window —
-- RLS controls *who* can read this table, not *how long* the data lives.


-- ---------------------------------------------------------------------
-- 4. Storage buckets
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public) values ('identity-documents', 'identity-documents', false)
  on conflict (id) do nothing;
insert into storage.buckets (id, name, public) values ('avatars', 'avatars', true)
  on conflict (id) do nothing;
-- Avatar/ảnh bìa upload thẳng lên đây qua signed upload URL (bỏ qua giới
-- hạn ~4.5MB body của Vercel Serverless Functions) — xem
-- migrations/archive/20260914_raise_avatar_cover_size_limit.sql.
update storage.buckets
set
  file_size_limit = 15728640, -- 15MB
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
where id = 'avatars';
-- Không còn bucket 'book-covers' riêng — ảnh bìa giờ đi qua kho thiết kế
-- dùng chung (bucket 'design-images', tạo ở phần 9), vì bìa sách cũng chỉ
-- là 1 "design_item" như minh hoạ khác, được books.cover_design_item_id
-- trỏ tới.

create policy "users upload their own identity documents"
  on storage.objects for insert
  with check (
    bucket_id = 'identity-documents'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "users and admins read identity documents appropriately"
  on storage.objects for select
  using (
    bucket_id = 'identity-documents'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin'))
    )
  );

create policy "avatars are publicly readable"
  on storage.objects for select
  using (bucket_id = 'avatars');

create policy "users upload and replace their own avatar"
  on storage.objects for insert
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "users update their own avatar"
  on storage.objects for update
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- ---------------------------------------------------------------------
-- 5. Chỉ super_admin được đổi role của bất kỳ ai
-- ---------------------------------------------------------------------
-- Bản trước chỉ chặn "không tự đổi role của chính mình" — vẫn còn lỗ
-- hổng: 1 admin thường vẫn đổi được role của NGƯỜI KHÁC (kể cả tự phong
-- thêm admin khác, hoặc phong ai đó lên admin tùy ý). Giờ chặt hơn: đổi
-- role — của bất kỳ ai, kể cả role của chính mình — chỉ hợp lệ nếu người
-- thực hiện đang có role = 'super_admin'.
create function public.enforce_role_change_authority()
returns trigger as $$
begin
  if new.role is distinct from old.role then
    -- auth.uid() is null nghĩa là câu lệnh chạy ngoài phiên người dùng
    -- thường (SQL Editor với quyền postgres, script dùng service role
    -- key, migration) — coi là ngữ cảnh tin cậy, cho qua. Đây cũng là
    -- cách duy nhất để tạo super_admin ĐẦU TIÊN (xem hướng dẫn cuối phần
    -- này), vì lúc đó chưa ai có role super_admin để tự cấp cho người
    -- khác qua app được.
    if auth.uid() is not null and not exists (
      select 1 from public.profiles p where p.id = auth.uid() and p.role = 'super_admin'
    ) then
      raise exception 'Only a super_admin can change a role';
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer;

create trigger enforce_role_change_authority
  before update on public.profiles
  for each row execute function public.enforce_role_change_authority();

-- Bootstrap super_admin đầu tiên (chạy 1 lần, trong SQL Editor — auth.uid()
-- ở đó là null nên đi qua được trigger trên):
--   update public.profiles set role = 'super_admin' where id = '<uuid của bạn>';
-- Từ sau đó, mọi thay đổi role khác phải đi qua session đăng nhập thật
-- của 1 super_admin (ví dụ 1 trang admin panel gọi update bằng chính
-- phiên đăng nhập của họ) — không dùng SQL Editor cho việc thường xuyên,
-- chỉ dùng đúng 1 lần lúc khởi tạo.

-- cccd_verified giờ có thể được set true tự động khi OCR khớp ảnh CCCD —
-- không chỉ lúc đăng ký (register/route.ts) mà cả khi cập nhật sau này
-- trong Thông tin cá nhân (api/profile/identity/route.ts). Bảo vệ y hệt
-- role ở trên: policy "update own profile" (auth.uid() = id) không tự
-- chặn cột nào ngoài role, nên nếu thiếu trigger này thì user thường tự
-- UPDATE profiles set cccd_verified = true được — xem
-- migrations/archive/20260826_add_profile_bank_info.sql.
create function public.enforce_cccd_verified_authority()
returns trigger as $$
begin
  if new.cccd_verified is distinct from old.cccd_verified then
    if auth.uid() is not null and not exists (
      select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')
    ) then
      raise exception 'cccd_verified can only be set by a trusted server context or an admin';
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer;

create trigger enforce_cccd_verified_authority
  before update on public.profiles
  for each row execute function public.enforce_cccd_verified_authority();

-- --- Nhật ký đổi quyền + đổi quyền nguyên tử (chỉ super_admin). Xem
-- migrations/archive/20260928_add_role_change_logs.sql. ---
create table if not exists public.role_change_logs (
  id uuid primary key default gen_random_uuid(),
  target_id uuid not null references public.profiles (id) on delete cascade,
  actor_id uuid references public.profiles (id) on delete set null,
  old_role public.user_role not null,
  new_role public.user_role not null,
  created_at timestamptz not null default now()
);

create index if not exists role_change_logs_target_idx
  on public.role_change_logs (target_id, created_at desc);

alter table public.role_change_logs enable row level security;
revoke all on public.role_change_logs from anon, authenticated;

-- Trả role sau khi đổi. Lỗi mang hint: actor_not_super_admin,
-- self_demotion, target_not_found.
create or replace function public.admin_set_user_role(
  p_actor_id uuid,
  p_target_id uuid,
  p_role public.user_role
)
returns public.user_role
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old public.user_role;
begin
  if not exists (
    select 1 from public.profiles where id = p_actor_id and role = 'super_admin'
  ) then
    raise exception 'Only a super_admin can change a role' using hint = 'actor_not_super_admin';
  end if;

  if p_actor_id = p_target_id and p_role <> 'super_admin' then
    raise exception 'A super_admin cannot demote themselves' using hint = 'self_demotion';
  end if;

  select role into v_old from public.profiles where id = p_target_id for update;
  if v_old is null then
    raise exception 'Profile % not found', p_target_id using hint = 'target_not_found';
  end if;

  if v_old = p_role then
    return v_old;
  end if;

  update public.profiles set role = p_role where id = p_target_id;
  insert into public.role_change_logs (target_id, actor_id, old_role, new_role)
  values (p_target_id, p_actor_id, v_old, p_role);

  return p_role;
end;
$$;

revoke execute on function public.admin_set_user_role(uuid, uuid, public.user_role) from public, anon, authenticated;
grant execute on function public.admin_set_user_role(uuid, uuid, public.user_role) to service_role;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/02_books_and_chapters.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 02 — Truyện & chương  (02_books_and_chapters.sql)
-- =======================================================================
-- Phạm vi: books/chapters, giá + độc quyền, chương cuối, nhân vật, tags +
-- lượt xem, soft-delete, genre, GRANT cột của books, kiểm duyệt cấp
-- chương/truyện, xoá chương nháp + sắp xếp chương.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     books, chapters, character_follows, character_trope_votes,
--     chapter_moderation_actions, book_moderation_actions,
--     book_exclusivity_events, character_book_links,
--     character_chapter_reviews, story_terms
--   Hàm:
--     increment_book_view_count, set_book_published_at,
--     reorder_book_chapters, log_book_exclusivity_event,
--     admin_set_book_exclusive, review_character_appearances,
--     public_character_appearances, check_chapter_background_path,
--     bump_chapter_content_version, touch_story_term
--
-- Gộp từ migration (migrations/archive/):
--   20260819_add_book_genre.sql, 20260820_add_chapter_price.sql,
--   20260824_add_book_tags_and_view_count.sql,
--   20260824_add_chapter_is_last.sql,
--   20260825_restrict_books_column_grants.sql,
--   20260826_add_book_exclusivity.sql, 20260826_add_book_soft_delete.sql,
--   20260901_add_manuscript_share.sql, 20260906_add_book_synopsis_grant.sql,
--   20260908_add_book_moderation.sql,
--   20260908_add_chapter_moderation_and_notifications.sql,
--   20260909_add_chapter_audio_url_and_price.sql,
--   20260919_add_characters.sql, 20260925_add_chapter_delete_and_reorder.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--   + migrations/20260930_book_exclusivity_default_and_history.sql
--   + migrations/20261009_character_appearance_reviews.sql
--   + migrations/20261009_chapter_background_image.sql
--   + migrations/20261009_chapter_content_version.sql
--   + migrations/20261009_story_terms.sql
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 3. Books & chapters (minimal starting model for author + reading flows)
-- ---------------------------------------------------------------------
create table public.books (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references auth.users (id) on delete cascade,
  title text not null,
  slug text unique not null,
  synopsis text,
  -- Không có cột ảnh bìa ở đây — cột `cover_design_item_id` được thêm
  -- bằng ALTER TABLE ở phần 9, sau khi bảng design_items tồn tại (không
  -- thể tham chiếu forward tới 1 bảng chưa được tạo).
  published boolean not null default false,
  created_at timestamptz not null default now(),
  -- --- Soft-delete cho books — KHÔNG có DELETE thật/policy delete/GRANT
  -- delete ở đâu cả. deleted_at is null = còn sống. Điều kiện được phép xoá
  -- (chưa published, hoặc published nhưng không exclusive; và không có
  -- purchase_transactions nào của chương thuộc sách) enforce ở API route
  -- (src/app/api/authoring/books/[bookId]/route.ts, DELETE) — không ở DB,
  -- vì purchase_transactions.chapter_id là uuid trần, không FK, và rule
  -- phụ thuộc business logic. Xem migrations/archive/20260826_add_book_soft_delete.sql.
  -- Khai báo ngay trong CREATE TABLE (không ALTER ở cuối phần 3 như trước)
  -- vì policy "published books are public" + policy của chapters/characters
  -- ngay bên dưới đọc cột này. ---
  deleted_at timestamptz,
  -- "Hoàn thiện" — xem phần 12e (prevent_unfinalize_book +
  -- lock_manuscript_grants_on_finalize) và
  -- migrations/archive/20260901_add_manuscript_share.sql. Khai báo ở đây (không
  -- ALTER ở phần 12e như trước) vì GRANT UPDATE cột của books (ngay trước
  -- phần 9) có finalized_at.
  finalized_at timestamptz
);

alter table public.books enable row level security;

-- deleted_at is null: sách bị soft-delete (phần 3b, xem
-- migrations/archive/20260826_add_book_soft_delete.sql) không còn hiện với khách
-- công khai, dù published vẫn true. Tác giả (auth.uid() = author_id) vẫn
-- thấy được để khôi phục.
create policy "published books are public"
  on public.books for select
  using ((published and deleted_at is null) or auth.uid() = author_id);

create policy "authors manage their own books"
  on public.books for insert
  with check (auth.uid() = author_id);

create policy "authors update their own books"
  on public.books for update
  using (auth.uid() = author_id);

create table public.chapters (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  title text not null,
  content text not null,
  order_index integer not null,
  published boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.chapters enable row level security;

create policy "published chapters follow their book's visibility"
  on public.chapters for select
  using (
    published and exists (
      select 1 from public.books b where b.id = book_id and b.published and b.deleted_at is null
    )
    or exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid())
  );

create policy "authors manage chapters on their own books"
  on public.chapters for insert
  with check (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid()));

create policy "authors update chapters on their own books"
  on public.chapters for update
  using (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid()));

-- --- Giá + độc quyền — panel xuất bản (src/components/author/publish-panel.tsx).
-- price: số token đọc chương, 0 = miễn phí (không CHECK > 0 như
-- purchase_transactions.amount — đó là số tiền 1 giao dịch thật, đây là
-- giá niêm yết). is_exclusive: mặc định true, khớp UI mock cũ. Không cần
-- RLS/trigger riêng — 2 cột thường, đã được policy update ở trên cover.
-- Xem migrations/archive/20260820_add_chapter_price.sql. ---
alter table public.chapters
  add column price integer not null default 0;

alter table public.chapters
  add constraint chapters_price_check check (price >= 0);

alter table public.chapters
  add column is_exclusive boolean not null default true;

-- --- Link audio + giá audio riêng — panel xuất bản, hàng "Truyện audio"
-- chỉ hiện khi audio_url có giá trị (src/components/author/publish-panel.tsx).
-- Link đơn giản do tác giả tự dán, KHÔNG qua cơ chế "share link nội bộ
-- id&token" của chapter_audio_links/audio_narrations (ChapterAudioPanel) —
-- 2 cơ chế song song, không đụng nhau. audio_price CHƯA enforce chặn nghe,
-- chỉ lưu giá niêm yết — xem
-- migrations/archive/20260909_add_chapter_audio_url_and_price.sql. ---
alter table public.chapters
  add column audio_url text;

alter table public.chapters
  add column audio_price integer not null default 0;

alter table public.chapters
  add constraint chapters_audio_price_check check (audio_price >= 0);

-- --- Chương cuối — checkbox 1 chiều ở chapter-editor.tsx, dùng để tính
-- trạng thái "Đã hoàn thành" ở trang giới thiệu truyện (/truyen/[slug]).
-- Tối đa 1 chương/sách được true, và KHÔNG được đổi lại false (trigger
-- dưới đây chặn ở mức DB, áp dụng cả với service-role key).
-- Xem migrations/archive/20260824_add_chapter_is_last.sql. ---
alter table public.chapters
  add column is_last_chapter boolean not null default false;

create unique index chapters_one_last_chapter_per_book_idx
  on public.chapters (book_id) where is_last_chapter;

create function public.prevent_unset_last_chapter()
returns trigger as $$
begin
  if old.is_last_chapter = true and new.is_last_chapter = false then
    raise exception 'is_last_chapter is irreversible once set to true (chapter %)', old.id;
  end if;
  return new;
end;
$$ language plpgsql;

create trigger prevent_unset_last_chapter
  before update on public.chapters
  for each row execute function public.prevent_unset_last_chapter();

-- --- Hệ thống Nhân vật — công cụ THẬT cho tác giả quản lý nhân vật
-- trong truyện (không chỉ để mở khoá quest/thành tựu). role phân loại
-- rộng (chính diện/phản diện/trung lập); trope là free-text tác giả tự
-- gõ (vd "Ma vương", "Trượng nghĩa"), cùng tinh thần books.tags — không
-- danh mục cố định. Xem migrations/archive/20260919_add_characters.sql. ---
create table public.characters (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  name text not null check (char_length(trim(name)) > 0),
  role text not null default 'neutral' check (role in ('hero', 'villain', 'neutral')),
  trope text,
  created_at timestamptz not null default now()
);

create index characters_book_id_idx on public.characters (book_id);

alter table public.characters enable row level security;

-- Cùng 2 nhánh với "published chapters follow their book's visibility" ở
-- trên — công khai nếu sách đã publish, tác giả luôn xem được sách của
-- chính mình.
create policy "characters follow their book's visibility"
  on public.characters for select
  using (
    exists (select 1 from public.books b where b.id = book_id and b.published and b.deleted_at is null)
    or exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid())
  );

create policy "authors manage characters in their own books"
  on public.characters for all
  using (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid()))
  with check (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid()));

-- Nhân vật nào xuất hiện ở chương nào (n-n) — tác giả tự gắn khi soạn
-- chương (src/components/author/chapter-characters-panel.tsx).
create table public.chapter_characters (
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  character_id uuid not null references public.characters (id) on delete cascade,
  primary key (chapter_id, character_id)
);

create index chapter_characters_character_id_idx on public.chapter_characters (character_id);

alter table public.chapter_characters enable row level security;

create policy "chapter_characters follow their chapter's visibility"
  on public.chapter_characters for select
  using (
    exists (
      select 1 from public.chapters c join public.books b on b.id = c.book_id
      where c.id = chapter_id and c.published and b.published and b.deleted_at is null
    )
    or exists (
      select 1 from public.chapters c join public.books b on b.id = c.book_id
      where c.id = chapter_id and b.author_id = auth.uid()
    )
  );

create policy "authors tag characters in their own chapters"
  on public.chapter_characters for all
  using (
    exists (
      select 1 from public.chapters c join public.books b on b.id = c.book_id
      where c.id = chapter_id and b.author_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1 from public.chapters c join public.books b on b.id = c.book_id
      where c.id = chapter_id and b.author_id = auth.uid()
    )
  );

-- Độc giả follow 1 nhân vật — toggle, cùng pattern author_follows (phần 4).
create table public.character_follows (
  follower_id uuid not null references auth.users (id) on delete cascade,
  character_id uuid not null references public.characters (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, character_id)
);

create index character_follows_character_id_idx on public.character_follows (character_id);

alter table public.character_follows enable row level security;

create policy "users manage their own character follows"
  on public.character_follows for all
  using (auth.uid() = follower_id)
  with check (auth.uid() = follower_id);

-- Bình chọn "mẫu hình nhân vật yêu thích" trong 1 chương cụ thể — 1
-- vote/chương/user (unique), đổi ý thì UPDATE, không insert thêm.
create table public.character_trope_votes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  character_id uuid not null references public.characters (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, chapter_id)
);

create index character_trope_votes_character_id_idx on public.character_trope_votes (character_id);

alter table public.character_trope_votes enable row level security;

create policy "users manage their own trope votes"
  on public.character_trope_votes for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- --- Tags tự do (KHÁC genre — 1 sách vẫn 1 genre, xem phần 9) + lượt
-- xem. Xem migrations/archive/20260824_add_book_tags_and_view_count.sql. ---
alter table public.books
  add column tags text[] not null default '{}';

alter table public.books
  add constraint books_tags_length_check check (cardinality(tags) <= 20);

alter table public.books
  add column view_count integer not null default 0;

alter table public.books
  add constraint books_view_count_check check (view_count >= 0);

-- security definer: tăng view an toàn dưới race condition, và không cho
-- client tự set view_count bằng bất kỳ số nào — chỉ +1 đúng 1 sách
-- published/lần gọi. Escape hatch DUY NHẤT để đổi cột này.
create function public.increment_book_view_count(p_book_id uuid)
returns void as $$
  update public.books set view_count = view_count + 1
  where id = p_book_id and published;
$$ language sql security definer set search_path = public;

grant execute on function public.increment_book_view_count(uuid) to anon, authenticated;

-- --- Soft-delete cho books: cột deleted_at đã chuyển vào CREATE TABLE
-- public.books (đầu phần 3) — xem ghi chú ở đó. ---

-- --- Độc quyền chuyển lên cấp TRUYỆN (trước đây chỉ có chapters.is_exclusive
-- ở phần 3, không nhất quán giữa các chương cùng 1 sách). Cột
-- chapters.is_exclusive GIỮ NGUYÊN, không drop — app đã ngừng đọc/viết nó.
-- published_at: mốc để tính "khoá exclusivity 3 ngày sau khi publish" —
-- set đúng 1 lần bởi trigger dưới, KHÔNG có trong bất kỳ GRANT nào (tác
-- giả không được tự set/backdate). Rule 3-ngày enforce ở API route
-- (không phải CHECK/trigger — CHECK không re-evaluate theo now() khi
-- thời gian trôi qua, và admin override qua service-role phải bypass
-- được rule này mà service-role không bypass trigger/constraint).
-- Xem migrations/archive/20260826_add_book_exclusivity.sql.
-- Mặc định false (Tự do) từ migrations/20260930_book_exclusivity_default_and_history.sql
-- — chỉ độc quyền khi tác giả chủ động chọn. ---
alter table public.books
  add column is_exclusive boolean not null default false;

alter table public.books
  add column published_at timestamptz;

create function public.set_book_published_at()
returns trigger as $$
begin
  if old.published = false and new.published = true and new.published_at is null then
    new.published_at := now();
  end if;
  return new;
end;
$$ language plpgsql;

create trigger set_book_published_at
  before update on public.books
  for each row execute function public.set_book_published_at();

-- --- Genre — dùng bởi hệ thống sinh bìa tự động (src/lib/covers/*) khi
-- sách chưa có cover_design_item_id. text + CHECK, không phải enum, để sửa
-- 1 giá trị sai hay thêm thể loại chỉ cần đổi constraint, không phải mổ
-- lại type — đã đúng như vậy: 10 giá trị dưới đây là taxonomy CHÍNH THỨC
-- của nền tảng, thay thế 8 giá trị tạm ban đầu (xem
-- migrations/archive/20260825_update_book_genres.sql). Nullable: sách cũ chưa có
-- genre, code sinh bìa có nhánh fallback riêng cho null, không cần
-- database nói dối bằng default giả. Không cần RLS/trigger riêng — genre
-- là cột thường, đã được policy "authors update their own books" ở phần 3
-- cover sẵn (khác cover_design_item_id, không phải link chéo bảng cần
-- xác thực share_token). ---
alter table public.books
  add column genre text;

alter table public.books
  add constraint books_genre_check
  check (genre is null or genre in (
    'Linh dị', 'Cổ tích & Thần thoại', 'Dã sử', 'Trinh thám',
    'Tâm lý - tội phạm', 'Tình cảm', 'Đời sống - Xã hội',
    'Khoa học viễn tưởng', 'Tiên hiệp/ kiếm hiệp', 'Kỳ ảo'
  ));

create index books_genre_idx
  on public.books (genre) where genre is not null;

-- RLS ("authors update their own books", phần 3) chỉ kiểm AI được sửa
-- hàng, không kiểm CỘT NÀO — Postgres RLS không làm được việc đó ở cấp
-- cột. GRANT cấp cột dưới đây là lớp chặn bổ sung: dù đúng là chủ sách,
-- client chỉ sửa được đúng các cột đang thật sự có đường update từ code
-- (title/genre/tags qua PATCH /api/authoring/books/[bookId], published tự
-- flip khi publish chương đầu tiên) — không tự PATCH thẳng
-- view_count/author_id/... qua REST API của Supabase (anon key + JWT của
-- chính họ) để bỏ qua route app. Đặt ở đây (không phải ngay sau policy ở
-- phần 3) vì genre/tags chỉ vừa tồn tại tới điểm này trong file.
-- Xem migrations/archive/20260825_restrict_books_column_grants.sql. Danh sách
-- cột được mở rộng thêm deleted_at (soft-delete) và is_exclusive (độc
-- quyền cấp truyện) bởi migrations/archive/20260826_add_book_soft_delete.sql và
-- 20260826_add_book_exclusivity.sql, rồi finalized_at ("Hoàn thiện" —
-- Share bản thảo, phần 12e) bởi migrations/archive/20260901_add_manuscript_share.sql
-- — published_at CỐ Ý không có trong danh sách này, xem comment ở phần 3.
-- Cột `synopsis` được cộng thêm bởi migrations/archive/20260906_add_book_synopsis_grant.sql
-- — tác giả sửa tóm tắt truyện qua PATCH /api/authoring/books/[bookId].
revoke update on public.books from authenticated, anon;
grant update (title, genre, tags, published, deleted_at, is_exclusive, finalized_at, synopsis) on public.books to authenticated;

-- --- Admin duyệt/gỡ chương + Thông báo — xem
-- migrations/archive/20260908_add_chapter_moderation_and_notifications.sql.
-- Người gửi tin nhắn khi gỡ chương LÀ chính admin thực hiện thao tác đó
-- (tài khoản thật, không phải 1 tài khoản "hệ thống" ẩn danh riêng) — xem
-- api/admin/chapters/[chapterId]/route.ts. ---

-- Trạng thái gỡ/khôi phục chương của ADMIN — tách biệt hẳn với `published`
-- (published=false do admin gỡ phải phân biệt được với published=false vì
-- tác giả tự để nháp).
alter table public.chapters
  add column removed_at timestamptz,
  add column removed_by uuid references auth.users (id),
  add column removed_reason_group text,
  add column removed_reason_detail text;

-- Nhật ký MỌI lần gỡ/khôi phục (audit trail) — giữ lại lịch sử đầy đủ,
-- không chỉ trạng thái hiện tại ở chapters.removed_*.
create table public.chapter_moderation_actions (
  id uuid primary key default gen_random_uuid(),
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  book_id uuid not null references public.books (id) on delete cascade,
  author_id uuid not null references auth.users (id),
  admin_id uuid not null references auth.users (id),
  action text not null check (action in ('removed', 'restored')),
  reason_group text,
  reason_detail text,
  created_at timestamptz not null default now()
);

alter table public.chapter_moderation_actions enable row level security;

create policy "admins view chapter moderation actions"
  on public.chapter_moderation_actions for select
  using (exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role in ('admin', 'super_admin')
  ));

create index chapter_moderation_actions_chapter_idx
  on public.chapter_moderation_actions (chapter_id, created_at);

-- --- Kiểm duyệt CẤP TRUYỆN (book-level) — dùng chung kiến trúc với
-- kiểm duyệt cấp chương ở trên (bắt buộc lý do, audit trail, thông báo +
-- tin nhắn hệ thống từ chính admin thực hiện). books.deleted_at đã có sẵn
-- từ phần soft-delete phía trên — dùng lại, chỉ thêm 3 cột lý do. Xem
-- migrations/archive/20260908_add_book_moderation.sql. ---
alter table public.books
  add column removed_by uuid references auth.users (id),
  add column removed_reason_group text,
  add column removed_reason_detail text;

create table public.book_moderation_actions (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  author_id uuid not null references auth.users (id),
  admin_id uuid not null references auth.users (id),
  action text not null check (action in ('removed', 'restored')),
  reason_group text,
  reason_detail text,
  created_at timestamptz not null default now()
);

alter table public.book_moderation_actions enable row level security;

create policy "admins view book moderation actions"
  on public.book_moderation_actions for select
  using (exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role in ('admin', 'super_admin')
  ));

create index book_moderation_actions_book_idx
  on public.book_moderation_actions (book_id, created_at);

-- --- Lịch sử độc quyền: trigger ghi mọi lần tạo truyện + đổi is_exclusive;
-- admin đổi qua RPC admin_set_book_exclusive (bắt buộc lý do, đặt biến phiên
-- vinh.exclusivity_actor/_reason cho trigger đọc). Xem
-- migrations/20260930_book_exclusivity_default_and_history.sql. ---
create table public.book_exclusivity_events (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  -- null = sự kiện tạo truyện (trạng thái ban đầu).
  from_exclusive boolean,
  to_exclusive boolean not null,
  actor_id uuid references auth.users (id) on delete set null,
  actor_kind text not null check (actor_kind in ('author', 'admin', 'system')),
  reason text,
  created_at timestamptz not null default now()
);

create index book_exclusivity_events_book_idx
  on public.book_exclusivity_events (book_id, created_at);

alter table public.book_exclusivity_events enable row level security;

create policy "admins view book exclusivity events"
  on public.book_exclusivity_events for select
  using (exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role in ('admin', 'super_admin')
  ));

revoke insert, update, delete on public.book_exclusivity_events from anon, authenticated;

create function public.log_book_exclusivity_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_setting text := nullif(current_setting('vinh.exclusivity_actor', true), '');
  v_actor uuid;
  v_kind text;
  v_reason text := nullif(current_setting('vinh.exclusivity_reason', true), '');
begin
  if tg_op = 'UPDATE' and old.is_exclusive is not distinct from new.is_exclusive then
    return new;
  end if;

  if v_setting is not null and exists (
    select 1 from public.profiles where id = v_setting::uuid and role in ('admin', 'super_admin')
  ) then
    v_actor := v_setting::uuid;
    v_kind := 'admin';
  elsif auth.uid() is not null and auth.uid() = new.author_id then
    v_actor := auth.uid();
    v_kind := 'author';
    v_reason := null;
  else
    v_actor := auth.uid();
    v_kind := 'system';
    v_reason := null;
  end if;

  insert into public.book_exclusivity_events (book_id, from_exclusive, to_exclusive, actor_id, actor_kind, reason)
  values (
    new.id,
    case when tg_op = 'UPDATE' then old.is_exclusive end,
    new.is_exclusive,
    v_actor,
    v_kind,
    v_reason
  );
  return new;
end;
$$;

revoke execute on function public.log_book_exclusivity_event() from public, anon, authenticated;

create trigger log_book_exclusivity_event
  after insert or update of is_exclusive on public.books
  for each row execute function public.log_book_exclusivity_event();

create function public.admin_set_book_exclusive(
  p_book_id uuid,
  p_admin_id uuid,
  p_exclusive boolean,
  p_reason text
) returns public.books
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_book public.books;
begin
  -- Kiểm lại ở DB vì service-role bỏ qua RLS.
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Not an admin' using errcode = 'insufficient_privilege';
  end if;
  if v_reason is null then
    raise exception 'Reason is required' using errcode = 'check_violation', hint = 'exclusivity_reason_required';
  end if;

  perform set_config('vinh.exclusivity_actor', p_admin_id::text, true);
  perform set_config('vinh.exclusivity_reason', left(v_reason, 500), true);

  update public.books set is_exclusive = p_exclusive where id = p_book_id returning * into v_book;

  -- Xoá biến phiên ngay — không để lọt sang câu lệnh khác cùng transaction.
  perform set_config('vinh.exclusivity_actor', '', true);
  perform set_config('vinh.exclusivity_reason', '', true);

  return v_book; -- null nếu không có truyện
end;
$$;

revoke execute on function public.admin_set_book_exclusive(uuid, uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.admin_set_book_exclusive(uuid, uuid, boolean, text) to service_role;
-- --- Xoá chương nháp + sắp xếp thứ tự chương (tác giả, web + mobile).
-- Xem migrations/archive/20260925_add_chapter_delete_and_reorder.sql. ---
drop policy if exists "authors delete draft chapters on their own books" on public.chapters;
create policy "authors delete draft chapters on their own books"
  on public.chapters for delete
  using (
    not published
    and removed_at is null
    and not is_last_chapter
    and exists (
      select 1 from public.books b
      where b.id = book_id and b.author_id = auth.uid() and b.deleted_at is null
    )
  );

create or replace function public.reorder_book_chapters(p_book_id uuid, p_chapter_ids uuid[])
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_total integer;
  v_last uuid;
begin
  if not exists (
    select 1 from public.books
    where id = p_book_id and author_id = auth.uid() and deleted_at is null
  ) then
    raise exception 'Book % not found or not owned by caller', p_book_id;
  end if;

  -- Khoá các chương của sách: 2 lần sắp xếp song song không ghi đè lẫn nhau.
  perform 1 from public.chapters where book_id = p_book_id for update;
  select count(*) into v_total from public.chapters where book_id = p_book_id;

  if coalesce(array_length(p_chapter_ids, 1), 0) <> v_total
     or (select count(distinct x) from unnest(p_chapter_ids) as x) <> v_total
     or exists (
       select 1 from unnest(p_chapter_ids) as x
       where not exists (select 1 from public.chapters c where c.id = x and c.book_id = p_book_id)
     ) then
    raise exception 'Chapter list must contain every chapter of the book exactly once';
  end if;

  select id into v_last from public.chapters where book_id = p_book_id and is_last_chapter;
  if v_last is not null and p_chapter_ids[v_total] <> v_last then
    raise exception 'The last chapter must stay last';
  end if;

  update public.chapters c
     set order_index = t.ord
    from unnest(p_chapter_ids) with ordinality as t(id, ord)
   where c.id = t.id and c.book_id = p_book_id and c.order_index is distinct from t.ord::integer;
end;
$$;

revoke execute on function public.reorder_book_chapters(uuid, uuid[]) from public, anon;
grant execute on function public.reorder_book_chapters(uuid, uuid[]) to authenticated;

create index if not exists chapters_book_order_idx
  on public.chapters (book_id, order_index);

create index if not exists books_author_created_idx
  on public.books (author_id, created_at desc) where deleted_at is null;

-- Character management: 20260930_character_management.sql
alter table public.characters
  add column if not exists archived_at timestamptz,
  add column if not exists is_public boolean not null default true,
  add column if not exists show_role boolean not null default true,
  add column if not exists story_role text not null default 'supporting',
  add column if not exists aliases text,
  add column if not exists avatar_url text,
  add column if not exists description text,
  add column if not exists private_notes text;
-- Existing characters keep their previous visibility; new ones are private.
alter table public.characters alter column is_public set default false;

do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.characters'::regclass and conname = 'characters_profile_valid') then
    alter table public.characters add constraint characters_profile_valid check (
      char_length(name) <= 60 and char_length(trope) <= 40
      and story_role in ('main', 'supporting', 'cameo')
      and char_length(aliases) <= 200 and char_length(description) <= 2000
      and char_length(private_notes) <= 5000
      and (avatar_url is null or (char_length(avatar_url) <= 2048 and avatar_url ~ '^https://[^[:space:]]+$'))
    ) not valid;
  end if;
end $$;

-- Base table is author-only, including all private fields. The public view
-- deliberately runs with its owner's rights and exposes a fixed safe projection.
drop policy if exists "characters follow their book's visibility" on public.characters;
drop policy if exists "authors manage characters in their own books" on public.characters;
create policy "authors manage characters in their own books" on public.characters for all
  using (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid() and b.deleted_at is null))
  with check (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid() and b.deleted_at is null));
revoke delete, truncate, references, trigger on public.characters from public, anon, authenticated;

create or replace view public.public_characters with (security_barrier = true) as
select c.id, c.book_id, c.name,
  case when c.show_role then c.role else null::text end as role,
  c.trope, c.story_role, c.aliases, c.avatar_url, c.description, c.created_at
from public.characters c join public.books b on b.id = c.book_id
where c.is_public and c.archived_at is null and b.published and b.deleted_at is null;
revoke all on public.public_characters from public, anon, authenticated;
grant select on public.public_characters to anon, authenticated, service_role;

-- Only the transactional RPC may change chapter associations. Interactions
-- go through server endpoints, which verify visibility and chapter access.
revoke insert, update, delete, truncate, references, trigger on public.chapter_characters from public, anon, authenticated;
revoke insert, update, delete, truncate, references, trigger on public.character_trope_votes from public, anon, authenticated;
revoke insert, update, delete, truncate, references, trigger on public.character_follows from public, anon, authenticated;

create or replace function public.check_character_book() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if tg_table_name = 'characters' then
    if new.book_id is distinct from old.book_id then
      raise exception 'Cannot move a character to another book' using errcode = '23514';
    end if;
  elsif tg_table_name = 'chapters' then
    if new.book_id is distinct from old.book_id and exists (
      select 1 from public.chapter_characters cc where cc.chapter_id = old.id
    ) then
      raise exception 'Cannot move a chapter with character tags' using errcode = '23514';
    end if;
  elsif not exists (
    select 1 from public.chapters ch join public.characters c on c.book_id = ch.book_id
    where ch.id = new.chapter_id and c.id = new.character_id
  ) then
    raise exception 'Character must belong to the chapter book' using errcode = '23514';
  end if;
  return new;
end $$;
drop trigger if exists character_book_immutable on public.characters;
create trigger character_book_immutable before update of book_id on public.characters
for each row execute function public.check_character_book();
drop trigger if exists tagged_chapter_book_immutable on public.chapters;
create trigger tagged_chapter_book_immutable before update of book_id on public.chapters
for each row execute function public.check_character_book();
drop trigger if exists chapter_character_same_book on public.chapter_characters;
create trigger chapter_character_same_book before insert or update on public.chapter_characters
for each row execute function public.check_character_book();
drop trigger if exists trope_vote_same_book on public.character_trope_votes;
create trigger trope_vote_same_book before insert or update on public.character_trope_votes
for each row execute function public.check_character_book();

create or replace function public.set_chapter_characters(
  p_chapter_id uuid, p_character_ids uuid[], p_expected_character_ids uuid[] default null
) returns uuid[] language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_book_id uuid;
  v_current uuid[];
  v_next uuid[];
  v_expected uuid[];
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if p_character_ids is null or array_position(p_character_ids, null) is not null
    or cardinality(p_character_ids) > 500 or array_position(p_expected_character_ids, null) is not null then
    raise exception 'Invalid character list' using errcode = '22023';
  end if;
  -- Serialize all writers of the same chapter, including legacy clients.
  select ch.book_id into v_book_id from public.chapters ch
    join public.books b on b.id = ch.book_id
    where ch.id = p_chapter_id and b.author_id = auth.uid() and b.deleted_at is null
    for update of ch;
  if not found then raise exception 'Chapter not found or forbidden' using errcode = '42501'; end if;

  select coalesce(array_agg(character_id order by character_id), '{}'::uuid[]) into v_current
    from public.chapter_characters where chapter_id = p_chapter_id;
  select coalesce(array_agg(distinct x order by x), '{}'::uuid[]) into v_next from unnest(p_character_ids) x;
  if p_expected_character_ids is not null then
    select coalesce(array_agg(distinct x order by x), '{}'::uuid[]) into v_expected from unnest(p_expected_character_ids) x;
    if v_expected is distinct from v_current then
      raise exception 'Character list changed; reload before saving' using errcode = '40001';
    end if;
  end if;

  -- Lock referenced profiles until commit, so archive/move cannot race this check.
  perform 1 from public.characters where id = any(v_next) order by id for share;
  if exists (
    select 1 from unnest(v_next) x left join public.characters c on c.id = x
    where c.id is null or c.book_id <> v_book_id
      or (c.archived_at is not null and not (c.id = any(v_current)))
  ) then raise exception 'Invalid, archived or foreign character' using errcode = '22023'; end if;

  delete from public.chapter_characters where chapter_id = p_chapter_id and not (character_id = any(v_next));
  insert into public.chapter_characters(chapter_id, character_id)
    select p_chapter_id, x from unnest(v_next) x on conflict do nothing;
  return v_next;
end $$;
revoke all on function public.set_chapter_characters(uuid, uuid[], uuid[]) from public, anon;
grant execute on function public.set_chapter_characters(uuid, uuid[], uuid[]) to authenticated;

-- Character delete window: 20260930_character_delete_recent.sql
-- created_at is the delete window's clock, so clients must not set or move it
-- (the author RLS policy otherwise allows direct inserts/updates).
create or replace function public.guard_character_created_at() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
  elsif new.created_at is distinct from old.created_at then
    raise exception 'created_at is read-only' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists character_created_at_guard on public.characters;
create trigger character_created_at_guard before insert or update of created_at on public.characters
for each row execute function public.guard_character_created_at();

create or replace function public.delete_recent_character(p_book_id uuid, p_character_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_created_at timestamptz;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  -- Row lock: waits for in-flight chapter tagging (FOR SHARE) and blocks new tags.
  select c.created_at into v_created_at from public.characters c
    join public.books b on b.id = c.book_id
    where c.id = p_character_id and c.book_id = p_book_id
      and b.author_id = auth.uid() and b.deleted_at is null
    for update of c;
  if not found then raise exception 'Character not found or forbidden' using errcode = '42501'; end if;
  if v_created_at < now() - interval '15 minutes' then
    raise exception 'Delete window expired' using errcode = '55000', hint = 'expired';
  end if;
  if exists (select 1 from public.character_follows where character_id = p_character_id)
    or exists (select 1 from public.character_trope_votes where character_id = p_character_id) then
    raise exception 'Character has reader activity' using errcode = '55000', hint = 'reader_activity';
  end if;
  -- chapter_characters rows cascade.
  delete from public.characters where id = p_character_id;
end $$;
revoke all on function public.delete_recent_character(uuid, uuid) from public, anon;
grant execute on function public.delete_recent_character(uuid, uuid) to authenticated;


-- Character appearance scan reviews: 20261009_character_appearance_reviews.sql

-- How a character appears in ANOTHER book of the same author: 'main' lists
-- confirmed chapters, 'cameo' lists only the book title, 'dismissed' hides it
-- from future scans. The character's own book never has a row.
create table if not exists public.character_book_links (
  character_id uuid not null references public.characters (id) on delete cascade,
  book_id uuid not null references public.books (id) on delete cascade,
  appearance text not null check (appearance in ('main', 'cameo', 'dismissed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (character_id, book_id)
);
create index if not exists character_book_links_book_id_idx on public.character_book_links (book_id);

-- Per-chapter decisions. Own-book chapters only ever hold 'dismissed'
-- (confirmed ones live in chapter_characters); other books' chapters hold both.
create table if not exists public.character_chapter_reviews (
  character_id uuid not null references public.characters (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  decision text not null check (decision in ('confirmed', 'dismissed')),
  created_at timestamptz not null default now(),
  primary key (character_id, chapter_id)
);
create index if not exists character_chapter_reviews_chapter_id_idx on public.character_chapter_reviews (chapter_id);

alter table public.character_book_links enable row level security;
alter table public.character_chapter_reviews enable row level security;

drop policy if exists "authors read their characters' book links" on public.character_book_links;
create policy "authors read their characters' book links" on public.character_book_links for select
  using (exists (select 1 from public.characters c join public.books b on b.id = c.book_id
    where c.id = character_id and b.author_id = auth.uid() and b.deleted_at is null));
drop policy if exists "authors read their characters' chapter reviews" on public.character_chapter_reviews;
create policy "authors read their characters' chapter reviews" on public.character_chapter_reviews for select
  using (exists (select 1 from public.characters c join public.books b on b.id = c.book_id
    where c.id = character_id and b.author_id = auth.uid() and b.deleted_at is null));

-- Writes only through review_character_appearances.
revoke insert, update, delete, truncate, references, trigger on public.character_book_links from public, anon, authenticated;
revoke insert, update, delete, truncate, references, trigger on public.character_chapter_reviews from public, anon, authenticated;
revoke all on public.character_book_links from anon;
revoke all on public.character_chapter_reviews from anon;
grant select on public.character_book_links, public.character_chapter_reviews to authenticated;
grant all on public.character_book_links, public.character_chapter_reviews to service_role;

create or replace function public.review_character_appearances(
  p_character_id uuid,
  p_confirm_chapter_ids uuid[] default '{}',
  p_dismiss_chapter_ids uuid[] default '{}',
  p_reset_chapter_ids uuid[] default '{}',
  p_main_book_ids uuid[] default '{}',
  p_cameo_book_ids uuid[] default '{}',
  p_dismiss_book_ids uuid[] default '{}',
  p_reset_book_ids uuid[] default '{}'
) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_book_id uuid;
  v_chapters uuid[];
  v_books uuid[];
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if p_confirm_chapter_ids is null or p_dismiss_chapter_ids is null or p_reset_chapter_ids is null
    or p_main_book_ids is null or p_cameo_book_ids is null or p_dismiss_book_ids is null or p_reset_book_ids is null
    or array_position(p_confirm_chapter_ids || p_dismiss_chapter_ids || p_reset_chapter_ids, null) is not null
    or array_position(p_main_book_ids || p_cameo_book_ids || p_dismiss_book_ids || p_reset_book_ids, null) is not null
    or cardinality(p_confirm_chapter_ids || p_dismiss_chapter_ids || p_reset_chapter_ids) > 5000
    or cardinality(p_main_book_ids || p_cameo_book_ids || p_dismiss_book_ids || p_reset_book_ids) > 500 then
    raise exception 'Invalid review list' using errcode = '22023';
  end if;
  v_chapters := p_confirm_chapter_ids || p_dismiss_chapter_ids || p_reset_chapter_ids;
  v_books := p_main_book_ids || p_cameo_book_ids || p_dismiss_book_ids || p_reset_book_ids;
  -- One decision per chapter/book per call.
  if (select count(distinct x) from unnest(v_chapters) x) <> cardinality(v_chapters)
    or (select count(distinct x) from unnest(v_books) x) <> cardinality(v_books) then
    raise exception 'Conflicting decisions' using errcode = '22023';
  end if;

  -- Lock like set_chapter_characters, so archive/delete cannot race this.
  select c.book_id into v_book_id from public.characters c join public.books b on b.id = c.book_id
    where c.id = p_character_id and b.author_id = auth.uid() and b.deleted_at is null and c.archived_at is null
    for share of c;
  if not found then raise exception 'Character not found, archived or forbidden' using errcode = '42501'; end if;

  if exists (
    select 1 from unnest(v_books) x left join public.books b on b.id = x
    where b.id is null or b.author_id <> auth.uid() or b.deleted_at is not null or b.id = v_book_id
  ) then raise exception 'Invalid or foreign book' using errcode = '22023'; end if;
  -- Serialize with set_chapter_characters on the same chapters.
  perform 1 from public.chapters where id = any(v_chapters) order by id for update;
  if exists (
    select 1 from unnest(v_chapters) x left join public.chapters ch on ch.id = x
      left join public.books b on b.id = ch.book_id
    where ch.id is null or b.author_id <> auth.uid() or b.deleted_at is not null
  ) or exists (
    select 1 from public.chapters ch where ch.id = any(p_confirm_chapter_ids) and ch.removed_at is not null
  ) then raise exception 'Invalid or foreign chapter' using errcode = '22023'; end if;

  delete from public.character_book_links where character_id = p_character_id and book_id = any(p_reset_book_ids);
  insert into public.character_book_links (character_id, book_id, appearance)
    select p_character_id, x, 'main' from unnest(p_main_book_ids) x
    union all select p_character_id, x, 'cameo' from unnest(p_cameo_book_ids) x
    union all select p_character_id, x, 'dismissed' from unnest(p_dismiss_book_ids) x
  on conflict (character_id, book_id) do update set appearance = excluded.appearance, updated_at = now();

  -- Another book's chapters can only be confirmed while that book is 'main'.
  if exists (
    select 1 from public.chapters ch where ch.id = any(p_confirm_chapter_ids) and ch.book_id <> v_book_id
      and not exists (select 1 from public.character_book_links l
        where l.character_id = p_character_id and l.book_id = ch.book_id and l.appearance = 'main')
  ) then raise exception 'Book is not a main appearance' using errcode = '22023'; end if;

  delete from public.character_chapter_reviews where character_id = p_character_id
    and chapter_id = any(p_reset_chapter_ids || p_confirm_chapter_ids);
  insert into public.chapter_characters (chapter_id, character_id)
    select ch.id, p_character_id from public.chapters ch
    where ch.id = any(p_confirm_chapter_ids) and ch.book_id = v_book_id
  on conflict do nothing;
  insert into public.character_chapter_reviews (character_id, chapter_id, decision)
    select p_character_id, ch.id, 'confirmed' from public.chapters ch
    where ch.id = any(p_confirm_chapter_ids) and ch.book_id <> v_book_id
    union all
    -- An already tagged own-book chapter is untagged from the chapter panel, not here.
    select p_character_id, ch.id, 'dismissed' from public.chapters ch
    where ch.id = any(p_dismiss_chapter_ids) and not (ch.book_id = v_book_id and exists (
      select 1 from public.chapter_characters cc where cc.chapter_id = ch.id and cc.character_id = p_character_id))
  on conflict (character_id, chapter_id) do update set decision = excluded.decision, created_at = now();
end $$;
revoke all on function public.review_character_appearances(uuid, uuid[], uuid[], uuid[], uuid[], uuid[], uuid[], uuid[]) from public, anon;
grant execute on function public.review_character_appearances(uuid, uuid[], uuid[], uuid[], uuid[], uuid[], uuid[], uuid[]) to authenticated;

-- Reader-facing list behind the hover popover: only public, unarchived
-- characters of a published book, and only published, unremoved chapters of
-- published books. chapter_id is null for a cameo book.
create or replace function public.public_character_appearances(p_character_id uuid)
returns table (book_id uuid, book_title text, appearance text, chapter_id uuid, chapter_title text, order_index integer)
language sql stable security definer set search_path = public, pg_temp as $$
  with ch as (
    select c.id, c.book_id from public.characters c join public.books b on b.id = c.book_id
    where c.id = p_character_id and c.is_public and c.archived_at is null and b.published and b.deleted_at is null
  )
  select b.id, b.title, 'own'::text, x.id, x.title, x.order_index
    from ch join public.chapter_characters cc on cc.character_id = ch.id
    join public.chapters x on x.id = cc.chapter_id and x.book_id = ch.book_id
    join public.books b on b.id = x.book_id
    where x.published and x.removed_at is null
  union all
  select b.id, b.title, 'main'::text, x.id, x.title, x.order_index
    from ch join public.character_book_links l on l.character_id = ch.id and l.appearance = 'main'
    join public.books b on b.id = l.book_id and b.published and b.deleted_at is null
    join public.character_chapter_reviews r on r.character_id = ch.id and r.decision = 'confirmed'
    join public.chapters x on x.id = r.chapter_id and x.book_id = b.id
    where x.published and x.removed_at is null
  union all
  select b.id, b.title, 'cameo'::text, null::uuid, null::text, null::integer
    from ch join public.character_book_links l on l.character_id = ch.id and l.appearance = 'cameo'
    join public.books b on b.id = l.book_id and b.published and b.deleted_at is null
  order by 3, 2, 6;
$$;
revoke all on function public.public_character_appearances(uuid) from public;
grant execute on function public.public_character_appearances(uuid) to anon, authenticated, service_role;


-- Chapter background image: 20261009_chapter_background_image.sql

alter table public.chapters add column if not exists background_image_path text;

-- Authors may update their chapters directly (RLS), so pin the path to the
-- book author's own upload folder and the route's file-name pattern: a chapter
-- can never point at someone else's image.
create or replace function public.check_chapter_background_path() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare
  v_author uuid;
begin
  if new.background_image_path is null then return new; end if;
  select author_id into v_author from public.books where id = new.book_id;
  if v_author is null or new.background_image_path !~ ('^' || v_author::text || '/chapter-bg-' || new.id::text || '-[0-9]{1,16}\.(webp|png)$') then
    raise exception 'Invalid chapter background path' using errcode = '23514';
  end if;
  return new;
end $$;
drop trigger if exists chapter_background_path_check on public.chapters;
create trigger chapter_background_path_check before insert or update of background_image_path on public.chapters
for each row execute function public.check_chapter_background_path();


-- Chapter content version (editor conflict check): 20261009_chapter_content_version.sql

alter table public.chapters add column if not exists content_version integer not null default 0;

-- Clients cannot set the counter: the trigger always derives it.
create or replace function public.bump_chapter_content_version() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if tg_op = 'INSERT' then
    new.content_version := 0;
  elsif new.content is distinct from old.content or new.title is distinct from old.title then
    new.content_version := old.content_version + 1;
  else
    new.content_version := old.content_version;
  end if;
  return new;
end $$;
drop trigger if exists chapter_content_version_bump on public.chapters;
create trigger chapter_content_version_bump before insert or update on public.chapters
for each row execute function public.bump_chapter_content_version();


-- Story terms (editor quick insert): 20261009_story_terms.sql

create table if not exists public.story_terms (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  kind text not null default 'other' check (kind in ('place', 'item', 'skill', 'organization', 'other')),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  aliases text check (char_length(aliases) <= 200),
  description text check (char_length(description) <= 2000),
  pinned boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (book_id, name)
);
create index if not exists story_terms_book_id_idx on public.story_terms (book_id);

alter table public.story_terms enable row level security;
drop policy if exists "authors manage terms in their own books" on public.story_terms;
create policy "authors manage terms in their own books" on public.story_terms for all
  using (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid() and b.deleted_at is null))
  with check (exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid() and b.deleted_at is null));

revoke all on public.story_terms from anon;
revoke truncate, references, trigger on public.story_terms from public, authenticated;
grant select, insert, delete on public.story_terms to authenticated;
-- A term never moves to another book; only these columns are editable.
revoke update on public.story_terms from authenticated;
grant update (kind, name, aliases, description, pinned) on public.story_terms to authenticated;
grant all on public.story_terms to service_role;

create or replace function public.touch_story_term() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists story_terms_touch on public.story_terms;
create trigger story_terms_touch before update on public.story_terms
for each row execute function public.touch_story_term();

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/03_reading.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 03 — Đọc truyện  (03_reading.sql)
-- =======================================================================
-- Phạm vi: Gợi ý (pgvector embedding + recommend_books), reading_history +
-- lượt đọc theo ngày, vote chương, tiến độ đọc, danh sách đọc, highlights,
-- reading_sessions + heartbeat phía server, comment neo đoạn văn, ranking
-- aggregates.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     reading_history, chapter_votes, book_progress, reading_lists,
--     reading_list_items, highlights, reading_sessions, anchored_comments
--   View:
--     book_read_counts_daily, chapter_vote_counts, book_chapter_stats
--   Hàm:
--     record_chapter_read, recommend_books, record_reading_heartbeat,
--     book_read_counts_between
--   Thêm cột vào bảng của file trước:
--     books.embedding
--
-- Gộp từ migration (migrations/archive/):
--   20260824_add_book_progress.sql, 20260824_add_chapter_votes.sql,
--   20260824_add_reading_lists.sql, 20260827_add_anchored_comments.sql,
--   20260827_add_reading_behavior_tables.sql,
--   20260831_add_book_read_counts_daily.sql,
--   20260910_add_anchored_comment_replies.sql,
--   20260910_add_book_progress_paragraph.sql,
--   20260917_add_reading_event_log.sql,
--   20260926_add_reading_session_tracking.sql,
--   20260926_add_scoring_tracking.sql
--   + migrations/20260929_add_hot_path_indexes.sql, migrations/20260929_add_ranking_aggregates.sql
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql
-- Tham chiếu tới file SAU chỉ nằm trong thân hàm plpgsql (bind lúc chạy,
-- không cần khi tạo): 11_contests.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 8. Gợi ý truyện (pgvector)
-- ---------------------------------------------------------------------

-- Kích thước vector tuỳ model embedding bạn dùng để sinh (ví dụ
-- text-embedding-3-small của OpenAI = 1536 chiều). Sinh embedding từ
-- title + synopsis (+ có thể vài chương đầu) mỗi khi sách được publish,
-- lưu vào cột này từ code server (không sinh trong SQL).
alter table public.books add column embedding vector(1536);

-- Lịch sử đọc — vừa là input để tính gợi ý, vừa là dữ liệu phân tích nói
-- chung (sách nào được đọc nhiều, bỏ dở ở đâu, v.v.).
create table public.reading_history (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  book_id uuid not null references public.books (id) on delete cascade,
  chapter_id uuid references public.chapters (id) on delete set null,
  read_at timestamptz not null default now()
);

alter table public.reading_history enable row level security;

-- SELECT-only cho chủ hàng — bảng này nuôi streak + achievement metric
-- (tiền thưởng thật) từ migrations/archive/20260917_add_reading_event_log.sql, nên
-- không còn cho phép user tự INSERT/UPDATE/DELETE thẳng qua Supabase
-- client nữa. Ghi DUY NHẤT qua record_chapter_read() (SECURITY DEFINER,
-- service_role) ở dưới.
create policy "users view their own reading history"
  on public.reading_history for select
  using (auth.uid() = user_id);

-- Gọi khi user thật sự đọc hết 1 chương (cuộn tới đoạn cuối cùng — xem
-- src/components/reading/reader.tsx +
-- src/app/api/books/[bookId]/reading-progress/route.ts). Dedupe theo
-- (user_id, chapter_id, NGÀY server/UTC) — trả NULL nếu đã ghi hôm nay, để
-- caller (TS) biết KHÔNG lặp lại side-effect (tăng tiến trình nhiệm vụ,
-- gọi streak) cho cùng 1 lần hoàn thành do client gửi lại. Xem
-- migrations/archive/20260917_add_reading_event_log.sql.
create function public.record_chapter_read(p_user_id uuid, p_book_id uuid, p_chapter_id uuid)
returns public.reading_history as $$
declare
  v_row public.reading_history;
begin
  if exists (
    select 1 from public.reading_history
    where user_id = p_user_id and chapter_id = p_chapter_id and read_at::date = current_date
  ) then
    return null;
  end if;

  insert into public.reading_history (user_id, book_id, chapter_id)
  values (p_user_id, p_book_id, p_chapter_id)
  returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

-- p_user_id trần — chỉ service_role gọi được, cùng lý do increment_task_progress.
revoke execute on function public.record_chapter_read from public, anon, authenticated;
grant execute on function public.record_chapter_read to service_role;

-- View công khai, đã ẩn danh (không có user_id) — số lượt đọc mỗi SÁCH
-- theo TỪNG NGÀY, dùng để tính bảng xếp hạng tuần/tháng/quý thật ở
-- /rankings (src/lib/rankings/get-book-rankings.ts). Cùng lý do
-- chapter_vote_counts ở dưới không bị RLS bảng gốc chặn: view chạy với
-- quyền OWNER. Xem migrations/archive/20260831_add_book_read_counts_daily.sql.
create view public.book_read_counts_daily as
  select book_id, date_trunc('day', read_at)::date as read_date, count(*)::integer as read_count
  from public.reading_history
  group by book_id, date_trunc('day', read_at)::date;

-- --- Vote theo-chương, dạng toggle (bấm lại = bỏ vote) — nút "Bình chọn"
-- trên trang đọc CHƯA được xây (phase sau); schema này chuẩn bị trước để
-- trang giới thiệu truyện có cột số để hiển thị (sẽ luôn là 0 cho tới khi
-- nút vote thật ra mắt). Bảng gốc chỉ chủ vote xem được dòng của mình
-- (giống reading_history) — aggregate công khai đi qua view riêng, giống
-- pattern public_design_items ở phần 9. Xem
-- migrations/archive/20260824_add_chapter_votes.sql. ---
create table public.chapter_votes (
  id uuid primary key default gen_random_uuid(),
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (chapter_id, user_id)
);

create index chapter_votes_chapter_id_idx on public.chapter_votes (chapter_id);

alter table public.chapter_votes enable row level security;

create policy "users manage their own chapter votes"
  on public.chapter_votes for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create view public.chapter_vote_counts as
  select chapter_id, count(*)::integer as vote_count
  from public.chapter_votes
  group by chapter_id;

-- Tổng vote của 1 SÁCH = SUM(vote_count) mọi chương thuộc sách đó, tính ở
-- tầng app — không cần view/cột riêng ở cấp books.

-- --- "Chương đọc gần nhất" cho nút "Tiếp tục đọc" — 1 dòng/cặp (user,
-- sách), tra O(1). Cố ý là bảng RIÊNG, không thêm unique vào
-- reading_history ở trên (bảng đó là log đầy đủ cho recommend_books() và
-- phân tích, không được rút gọn). Xem
-- migrations/archive/20260824_add_book_progress.sql. ---
create table public.book_progress (
  user_id uuid not null references auth.users (id) on delete cascade,
  book_id uuid not null references public.books (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  updated_at timestamptz not null default now(),
  primary key (user_id, book_id)
);

-- Nhớ ĐOẠN VĂN cụ thể trong chapter_id ở trên — null = chưa có/chưa cuộn
-- qua đoạn nào, reader.tsx coi như "bắt đầu từ đầu chương". Chỉ áp dụng
-- khi mở LẠI đúng chapter_id này — route reading-progress luôn ghi đè cả
-- 2 cột cùng lúc để không lệch nhau. Xem
-- migrations/archive/20260910_add_book_progress_paragraph.sql.
alter table public.book_progress
  add column last_paragraph_index integer check (last_paragraph_index is null or last_paragraph_index >= 0);

alter table public.book_progress enable row level security;

create policy "users manage their own book progress"
  on public.book_progress for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- --- "Đang nghe dở" cho Audio hub (audio_progress): đã chuyển xuống phần 9,
-- ngay sau bảng audio_narrations mà nó tham chiếu FK. ---

-- --- "Danh sách đọc" kiểu playlist YouTube — mỗi danh sách chứa nguyên
-- SÁCH (không phải chương lẻ), 1 user có nhiều danh sách. 2 bảng, giống
-- quan hệ books/chapters: 1 bảng cha (metadata danh sách) + 1 bảng con FK
-- vào cha (sách nào nằm trong danh sách nào). Route API thật (add/remove
-- item) dùng service-role + tự kiểm reading_lists.user_id = userId trước
-- khi ghi — RLS dưới đây chỉ defense-in-depth. Xem
-- migrations/archive/20260824_add_reading_lists.sql. ---
create table public.reading_lists (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(trim(name)) > 0),
  created_at timestamptz not null default now()
);

create index reading_lists_user_id_idx on public.reading_lists (user_id);

alter table public.reading_lists enable row level security;

create policy "users manage their own reading lists"
  on public.reading_lists for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create table public.reading_list_items (
  list_id uuid not null references public.reading_lists (id) on delete cascade,
  book_id uuid not null references public.books (id) on delete cascade,
  added_at timestamptz not null default now(),
  primary key (list_id, book_id)
);

create index reading_list_items_book_id_idx on public.reading_list_items (book_id);

alter table public.reading_list_items enable row level security;

-- Không có user_id trực tiếp trên bảng này — ownership đi qua
-- list_id -> reading_lists.user_id, giống pattern "chapters" join tới
-- "books.author_id" ở phần 3.
create policy "users manage items in their own reading lists"
  on public.reading_list_items for all
  using (exists (select 1 from public.reading_lists rl where rl.id = list_id and rl.user_id = auth.uid()))
  with check (exists (select 1 from public.reading_lists rl where rl.id = list_id and rl.user_id = auth.uid()));

-- Index gần-đúng cho tìm kiếm vector nhanh trên tập sách lớn (bỏ qua nếu
-- catalog còn nhỏ — dưới ~10k sách thì quét tuần tự vẫn đủ nhanh).
-- create index on public.books using ivfflat (embedding vector_cosine_ops) with (lists = 100);

-- Gợi ý = sách có embedding gần với "vector trung bình" các sách user đã
-- đọc gần đây, loại trừ sách đã đọc, chỉ lấy sách đã publish.
create function public.recommend_books(p_user_id uuid, p_limit integer default 10)
returns setof public.books as $$
declare
  v_profile_vector vector(1536);
begin
  -- Lưu ý: KHÔNG viết `select avg(embedding) ... order by ... limit 20`
  -- trực tiếp — vì avg() là aggregate nên toàn bộ hàng khớp điều kiện sẽ
  -- được gộp trước, ORDER BY/LIMIT ở ngoài chỉ tác dụng lên 1 dòng kết quả
  -- cuối cùng (vô nghĩa). Phải giới hạn 20 lượt đọc gần nhất trong subquery
  -- TRƯỚC, rồi mới avg() trên tập đã giới hạn đó.
  select avg(embedding) into v_profile_vector
  from (
    select b.embedding
    from public.reading_history rh
    join public.books b on b.id = rh.book_id
    where rh.user_id = p_user_id and b.embedding is not null
    order by rh.read_at desc
    limit 20 -- chỉ lấy 20 lượt đọc gần nhất, tránh gu đọc cũ kéo lệch gợi ý
  ) recent_reads;

  if v_profile_vector is null then
    -- Chưa có lịch sử đọc (user mới) — fallback: trả sách publish gần đây
    -- nhất thay vì rỗng. Cân nhắc đổi thành "sách trending" nếu có bảng đó.
    return query
      select * from public.books
      where published
      order by created_at desc
      limit p_limit;
  else
    return query
      select b.* from public.books b
      where b.published
        and b.embedding is not null
        and b.id not in (select book_id from public.reading_history where user_id = p_user_id)
      order by b.embedding <=> v_profile_vector -- cosine distance, càng nhỏ càng giống
      limit p_limit;
  end if;
end;
$$ language plpgsql stable;

-- Gọi từ Next.js: const { data } = await supabase.rpc('recommend_books', { p_user_id: userId });
-- `security invoker` mặc định (không thêm security definer) — hàm chạy
-- với quyền của người gọi, RLS của `books`/`reading_history` vẫn áp dụng
-- bình thường, không cần lo hàm này lộ dữ liệu ngoài phạm vi cho phép.


-- --- 10e. highlights + reading_sessions — dữ liệu hành vi đọc nền tảng,
-- công trình PHẢI XÂY MỚI (không có sẵn trước Quest System). Passive
-- signal — không gắn KPI ép buộc. Xem
-- migrations/archive/20260827_add_reading_behavior_tables.sql. ---
create table public.highlights (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  paragraph_index integer,
  char_start integer not null check (char_start >= 0),
  char_end integer not null check (char_end > char_start),
  created_at timestamptz not null default now()
);

create index highlights_chapter_id_idx on public.highlights (chapter_id);
create index highlights_user_id_idx on public.highlights (user_id);

alter table public.highlights enable row level security;

create policy "users manage their own highlights"
  on public.highlights for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create table public.reading_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  start_time timestamptz not null default now(),
  end_time timestamptz,
  drop_off_offset integer,
  check (end_time is null or end_time >= start_time),
  check (drop_off_offset is null or drop_off_offset >= 0)
);

create index reading_sessions_chapter_id_idx on public.reading_sessions (chapter_id);
create index reading_sessions_user_id_idx on public.reading_sessions (user_id, start_time);

alter table public.reading_sessions enable row level security;

-- Chỉ SELECT của chủ hàng — client KHÔNG tự ghi (trước đây policy "for all"
-- cho tự khai thời gian đọc qua PostgREST). Ghi duy nhất qua
-- record_reading_heartbeat() (service-role) ở cuối file — xem
-- migrations/archive/20260926_add_reading_session_tracking.sql.
create policy "users view their own reading sessions"
  on public.reading_sessions for select
  using (auth.uid() = user_id);
revoke insert, update, delete, truncate on public.reading_sessions from anon, authenticated;

-- --- 10f. anchored_comments — comment neo vị trí, cơ chế trả lời DUY
-- NHẤT cho quest cần "câu trả lời" (không trắc nghiệm/điền text tự do).
-- Dùng chung vị trí neo với highlights. Xem
-- migrations/archive/20260827_add_anchored_comments.sql. ---
create table public.anchored_comments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  paragraph_index integer,
  char_start integer not null check (char_start >= 0),
  char_end integer not null check (char_end > char_start),
  content text not null check (char_length(trim(content)) > 0),
  -- Polymorphic, giống quest_reset_events.quest_id — NULL cho comment
  -- thường (không trả lời quest nào).
  quest_id uuid,
  quest_source text check (quest_source is null or quest_source in ('task_template', 'hidden_quest')),
  created_at timestamptz not null default now(),
  check ((quest_id is null) = (quest_source is null))
);

-- Reply lồng 1 CẤP DUY NHẤT (không cho reply-vào-reply) — enforce ở API
-- route (api/chapters/[chapterId]/comments), không phải CHECK DB. Reply
-- copy chapter_id/paragraph_index/char_start/char_end từ hàng cha khi
-- ghi. Xem migrations/archive/20260910_add_anchored_comment_replies.sql.
alter table public.anchored_comments
  add column parent_comment_id uuid references public.anchored_comments (id) on delete cascade;

create index anchored_comments_chapter_id_idx on public.anchored_comments (chapter_id);
create index anchored_comments_quest_idx on public.anchored_comments (quest_id, quest_source) where quest_id is not null;
create index anchored_comments_parent_idx on public.anchored_comments (parent_comment_id) where parent_comment_id is not null;

-- Tác giả ghim TỐI ĐA 1 bình luận chương (paragraph_index NULL) mỗi chương —
-- chỉ server (service-role) ghi được cột này, trigger chặn anon/authenticated.
-- Xem migrations/20261006_chapter_pinned_comment.sql.
alter table public.anchored_comments add column pinned_at timestamptz;

create unique index anchored_comments_one_pin_per_chapter
  on public.anchored_comments (chapter_id)
  where pinned_at is not null;

create or replace function public.anchored_comments_guard_pin()
returns trigger
language plpgsql
as $$
begin
  if current_user in ('anon', 'authenticated')
     and new.pinned_at is distinct from (case when tg_op = 'UPDATE' then old.pinned_at else null end) then
    raise exception 'pinned_at chỉ được ghi qua server' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger anchored_comments_guard_pin
  before insert or update on public.anchored_comments
  for each row execute function public.anchored_comments_guard_pin();

alter table public.anchored_comments enable row level security;

-- Nội dung công khai dưới chương — ai cũng xem được, không cần đăng nhập.
create policy "anchored comments are publicly readable"
  on public.anchored_comments for select
  using (true);

create policy "users write their own anchored comments"
  on public.anchored_comments for insert
  with check (auth.uid() = user_id);

create policy "users update their own anchored comments"
  on public.anchored_comments for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy "users delete their own anchored comments"
  on public.anchored_comments for delete
  using (auth.uid() = user_id);

create policy "admins moderate anchored comments"
  on public.anchored_comments for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- --- Phiên đọc ghi ở server (Contest Engine Phase 2, P1): cột thời gian đọc
-- thật (active_seconds do server cộng theo khoảng thật giữa 2 nhịp 60 giây),
-- nguồn truy cập, đoạn xa nhất; record_reading_heartbeat() là đường ghi duy
-- nhất. Policy ở phần 10e chỉ còn SELECT. Xem
-- migrations/archive/20260926_add_reading_session_tracking.sql. ---

alter table public.reading_sessions
  add column if not exists book_id uuid references public.books (id) on delete cascade,
  add column if not exists active_seconds integer not null default 0,
  add column if not exists last_heartbeat_at timestamptz,
  add column if not exists max_paragraph integer,
  add column if not exists source text;

do $$ begin
  alter table public.reading_sessions add constraint reading_sessions_active_seconds_check check (active_seconds >= 0);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.reading_sessions add constraint reading_sessions_source_check
    check (source is null or source in ('contest', 'trending', 'search', 'profile', 'recommendation', 'other'));
exception when duplicate_object then null; end $$;

create index if not exists reading_sessions_book_user_idx on public.reading_sessions (book_id, user_id, start_time);

-- Trả id phiên (mới hoặc cũ) + active_seconds hiện tại.
-- p_session_id null / không khớp (người khác, chương khác, đã nguội > 30 phút)
-- → mở phiên mới.
alter table public.reading_sessions
  add column if not exists words_reached integer;

do $$ begin
  alter table public.reading_sessions add constraint reading_sessions_words_reached_check
    check (words_reached is null or words_reached >= 0);
exception when duplicate_object then null; end $$;

-- Slice 2.5a (migrations/archive/20260926_add_scoring_tracking.sql): thêm words_reached.
create or replace function public.record_reading_heartbeat(
  p_user_id uuid,
  p_session_id uuid,
  p_chapter_id uuid,
  p_paragraph integer,
  p_source text
) returns table (session_id uuid, active_seconds integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.reading_sessions;
  v_book uuid;
  v_words integer;
  v_elapsed numeric;
  v_source text := case when p_source in ('contest', 'trending', 'search', 'profile', 'recommendation', 'other') then p_source else null end;
begin
  -- Số chữ tới hết đoạn p_paragraph (mảng 1-based; vượt số đoạn thì lấy hết chương).
  select ch.book_id,
         public.contest_word_count(array_to_string(
           (string_to_array(ch.content, E'\n\n'))[1 : greatest(coalesce(p_paragraph, 0), 0) + 1], E'\n'))
    into v_book, v_words
  from public.chapters ch where ch.id = p_chapter_id;
  if v_book is null then
    raise exception 'Chapter % not found', p_chapter_id using hint = 'chapter_not_found';
  end if;

  if p_session_id is not null then
    select * into v_row from public.reading_sessions
    where id = p_session_id and user_id = p_user_id and chapter_id = p_chapter_id
      and last_heartbeat_at > now() - interval '30 minutes'
    for update;
  end if;

  if v_row.id is null then
    insert into public.reading_sessions (user_id, chapter_id, book_id, start_time, end_time, last_heartbeat_at, max_paragraph, words_reached, source)
    values (p_user_id, p_chapter_id, v_book, now(), now(), now(), greatest(coalesce(p_paragraph, 0), 0), v_words, v_source)
    returning * into v_row;
    return query select v_row.id, v_row.active_seconds;
    return;
  end if;

  -- Khoảng thời gian THẬT từ nhịp trước. Quá 90 giây = đã bỏ đi / tab ẩn → không cộng.
  v_elapsed := extract(epoch from (now() - v_row.last_heartbeat_at));
  update public.reading_sessions s
     set active_seconds = s.active_seconds + case when v_elapsed <= 90 then floor(v_elapsed)::integer else 0 end,
         last_heartbeat_at = now(),
         end_time = now(),
         max_paragraph = greatest(coalesce(s.max_paragraph, 0), coalesce(p_paragraph, 0)),
         words_reached = greatest(coalesce(s.words_reached, 0), v_words),
         drop_off_offset = greatest(coalesce(p_paragraph, 0), 0),
         source = coalesce(s.source, v_source)
   where s.id = v_row.id
  returning * into v_row;
  return query select v_row.id, v_row.active_seconds;
end;
$$;

revoke execute on function public.record_reading_heartbeat(uuid, uuid, uuid, integer, text) from public, anon, authenticated;
grant execute on function public.record_reading_heartbeat(uuid, uuid, uuid, integer, text) to service_role;

-- ===========================================================================
-- Hot-path indexes — migrations/20260929_add_hot_path_indexes.sql
-- ===========================================================================
create index if not exists reading_history_user_chapter_read_idx
  on public.reading_history (user_id, chapter_id, read_at);
create index if not exists reading_history_user_read_at_idx
  on public.reading_history (user_id, read_at desc) include (book_id);

-- ===========================================================================
-- Ranking aggregates — migrations/20260929_add_ranking_aggregates.sql
-- ===========================================================================
create index if not exists reading_history_read_at_idx
  on public.reading_history (read_at) include (book_id);

create or replace function public.book_read_counts_between(p_from timestamptz, p_to timestamptz)
returns table (book_id uuid, read_count integer)
language sql
stable
security definer
set search_path = public
as $$
  select rh.book_id, count(*)::integer as read_count
  from public.reading_history rh
  where rh.read_at >= p_from and rh.read_at < p_to
  group by rh.book_id;
$$;

revoke execute on function public.book_read_counts_between(timestamptz, timestamptz) from public;
grant execute on function public.book_read_counts_between(timestamptz, timestamptz) to anon, authenticated, service_role;

-- 2. Thống kê chương đã publish theo sách — thay cho việc tải mọi hàng
-- chapters để đếm (home, rankings, thẻ truyện). Chạy với quyền owner nên
-- lọc ĐÚNG điều kiện công khai của policy "published chapters follow their
-- book's visibility": chương published của sách published, chưa xoá.
-- Track first publication, rather than draft creation or metadata edits.
alter table public.chapters add column if not exists published_at timestamptz;

-- Historical publication times were not recorded; created_at is the fallback.
update public.chapters set published_at = created_at
where published and published_at is null;

create or replace function public.set_chapter_published_at()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.published_at := case when new.published then now() else null end;
  else
    new.published_at := old.published_at;
    if new.published and not old.published and old.published_at is null then
      new.published_at := now();
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists set_chapter_published_at on public.chapters;
create trigger set_chapter_published_at
before insert or update on public.chapters
for each row execute function public.set_chapter_published_at();

create or replace view public.book_chapter_stats as
  select c.book_id,
         count(*)::integer as published_chapter_count,
         bool_or(c.is_last_chapter) as has_published_last_chapter,
         max(coalesce(c.published_at, c.created_at)) as latest_published_chapter_at
  from public.chapters c
  join public.books b on b.id = c.book_id
  where c.published and b.published and b.deleted_at is null
  group by c.book_id;

grant select on public.book_chapter_stats to anon, authenticated, service_role;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/04_wallet_and_payments.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 04 — Ví token & thanh toán  (04_wallet_and_payments.sql)
-- =======================================================================
-- Phạm vi: Cột ví/phạt chụp màn hình/ngân hàng trên profiles,
-- transaction_type/status, transactions + apply_transaction(), settle
-- pending, nạp tiền, rút tiền, mua chương, thưởng nền tảng.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     transactions, deposit_transactions, withdrawal_requests,
--     purchase_transactions, platform_revenue_entries, platform_bonus_grants
--   Hàm:
--     apply_transaction, settle_pending_transaction,
--     settle_due_pending_transactions, create_withdrawal_request,
--     mark_withdrawal_result, create_purchase, grant_platform_bonus
--   Kiểu (enum):
--     transaction_type, transaction_status, deposit_status,
--     withdrawal_status
--   Thêm cột vào bảng của file trước:
--     profiles.{token_balance, token_balance_pending,
--     screenshot_penalty_count, screenshot_penalty_expires_at,
--     screenshot_penalty_banned, screenshot_penalty_last_offense_at,
--     cccd_last4, bank_code, bank_name, bank_account_number,
--     bank_account_name}
--
-- Gộp từ migration (migrations/archive/):
--   20260806_add_penalty_percent.sql, 20260807_wallet_ledger_extension.sql,
--   20260826_add_profile_bank_info.sql, 20260827_add_bank_account_name.sql,
--   20260827_add_quest_reward_transaction_type.sql,
--   20260827_add_streak_bonus_transaction_type.sql,
--   20260827_add_streak_rescue_transaction_type.sql,
--   20260827_drop_stale_apply_transaction_overloads.sql,
--   20260827_restrict_sensitive_rpc_execute_grants.sql,
--   20260901_add_order_earning_transaction_type.sql,
--   20260901_add_order_payment_transaction_type.sql,
--   20260901_add_order_refund_transaction_type.sql,
--   20260908_add_achievement_bonus_transaction_type.sql,
--   20260909_add_purchase_transactions_unique_buyer_chapter.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- =======================================================================
-- Phần bổ sung: ví token & lịch sử giao dịch, nhiệm vụ hàng ngày, gợi ý
-- truyện. Ba phần độc lập, thêm phần nào cần trước cũng được.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 6. Ví token & lịch sử giao dịch
-- ---------------------------------------------------------------------
-- Thiết kế cố ý: KHÔNG cho user tự insert vào `transactions`. Nếu cho
-- phép insert trực tiếp (dù có RLS "chỉ insert cho chính mình"), user vẫn
-- có thể tự cộng token cho bản thân bằng cách gửi amount dương. Mọi thay
-- đổi số dư phải đi qua hàm `apply_transaction()` bên dưới — hàm này
-- security definer, chỉ gọi được từ code server tin cậy (route handler
-- dùng service role, hoặc từ trigger/hàm khác trong DB như
-- `claim_daily_task`), không bao giờ expose để client gọi RPC trực tiếp
-- với amount tự chọn.

alter table public.profiles add column token_balance integer not null default 0;
-- Doanh thu chia sẻ tác giả (purchase_credit) còn trong hold period — xem
-- phần 6b. Hiện ra cho user thấy, nhưng KHÔNG tiêu/rút được cho tới khi
-- settle_due_pending_transactions() chuyển sang token_balance.
alter table public.profiles add column token_balance_pending integer not null default 0 check (token_balance_pending >= 0);
alter table public.profiles add column screenshot_penalty_count integer not null default 0;
alter table public.profiles add column screenshot_penalty_expires_at timestamptz;
alter table public.profiles add column screenshot_penalty_banned boolean not null default false;
alter table public.profiles add column screenshot_penalty_last_offense_at timestamptz;

-- Ngân hàng thụ hưởng để rút token (src/components/profile/bank-info-form.tsx)
-- + 4 chữ số cuối CCCD để hiện dạng che bớt trong Thông tin cá nhân, không
-- cần SELECT bảng identity_verifications nhạy cảm hơn cho việc đó — xem
-- migrations/archive/20260826_add_profile_bank_info.sql. Rút token
-- (create_withdrawal_request bên dưới, cùng phần 6) chỉ dùng được khi
-- cccd_verified = true VÀ đủ 3 cột ngân hàng — xem
-- WithdrawalService.requestWithdrawal.
alter table public.profiles add column cccd_last4 text;
alter table public.profiles add column bank_code text;
alter table public.profiles add column bank_name text;
alter table public.profiles add column bank_account_number text;

-- Tên chủ tài khoản ngân hàng — người dùng TỰ NHẬP, KHÔNG ép = real_name
-- nữa (xem migrations/archive/20260827_add_bank_account_name.sql: chủ tài khoản
-- có thể khác người lập hồ sơ — mượn tài khoản người thân — và nhiều
-- ngân hàng in tên không dấu, so khớp cứng với real_name có dấu sẽ sai
-- dù đúng người). Thông tin do người dùng khai, sai thì trách nhiệm
-- thuộc về người dùng.
alter table public.profiles add column bank_account_name text;

-- bio + nickname_updated_at: đã chuyển vào CREATE TABLE public.profiles
-- (phần 1) — view author_public_profiles cần cột bio tồn tại trước.

create type public.transaction_type as enum (
  'signup_bonus', 'daily_task_reward', 'purchase_chapter', 'topup', 'refund', 'admin_adjustment', 'screenshot_penalty',
  -- 'purchase_chapter' ở trên là vế trừ của người mua; 'purchase_credit' là
  -- vế cộng (pending) cho tác giả — xem phần 6e — tách riêng để không bao
  -- giờ lẫn 2 chiều của 1 giao dịch khi rà lịch sử.
  'purchase_credit', 'withdrawal', 'platform_bonus',
  -- Thêm bởi migrations/archive/20260827_add_quest_reward_transaction_type.sql,
  -- 20260827_add_streak_bonus_transaction_type.sql,
  -- 20260827_add_streak_rescue_transaction_type.sql.
  'quest_reward', 'streak_bonus', 'streak_rescue',
  -- Hệ thống giao dịch commission (phần 12) — 'order_payment' là vế trừ
  -- ngay của buyer khi đặt cọc/thanh toán; 'order_earning' là vế cộng
  -- (pending, hold period) của seller tại thời điểm buyer_confirmed/
  -- auto_confirmed — xem phần 12b, KHÔNG ghi lúc đặt cọc. Thêm bởi
  -- migrations/archive/20260901_add_order_payment_transaction_type.sql,
  -- 20260901_add_order_earning_transaction_type.sql.
  'order_payment', 'order_earning',
  -- Hoàn tiền khi hủy Order (Mục 5.1) — cộng ngay (status='completed'),
  -- không qua hold period. Thêm bởi
  -- migrations/archive/20260901_add_order_refund_transaction_type.sql.
  'order_refund',
  -- Thưởng thành tựu (author/narrator/designer) — reference_type =
  -- 'achievement', reference_id = achievement_templates.id. Chỉ ghi khi
  -- achievement_templates.reward_tokens > 0. Thêm bởi
  -- migrations/archive/20260908_add_achievement_bonus_transaction_type.sql.
  'achievement_bonus'
);

create type public.transaction_status as enum (
  'pending',    -- đã cộng vào token_balance_pending, chưa tiêu/rút được
  'processing', -- đã trừ/cộng token_balance rồi, đang chờ xác nhận từ bên ngoài (payout)
  'available',  -- 1 entry pending đã tới hạn và được settle
  'completed',  -- trạng thái cuối, bình thường cho mọi entry ngay-lập-tức
  'failed',     -- lời gọi ngoài (payout) thất bại, đã hoàn tiền
  'reversed'    -- entry bị đảo ngược sau đó bởi 1 refund/tranh chấp
);

create table public.transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  type public.transaction_type not null,
  amount integer not null, -- dương = cộng, âm = trừ
  penalty_percent numeric not null default 0,
  balance_after integer not null, -- snapshot token_balance sau giao dịch, phục vụ đối soát
  -- snapshot token_balance_pending sau giao dịch — null trừ khi status='pending'.
  pending_balance_after integer,
  status public.transaction_status not null default 'completed',
  available_at timestamptz, -- khi nào 1 entry 'pending' được settle — null nếu available ngay
  -- liên kết 2 chiều: vế purchase_chapter <-> purchase_credit của 1 giao
  -- dịch mua, hoặc vế withdrawal <-> refund nếu payout thất bại.
  related_transaction_id uuid references public.transactions (id),
  reference_type text, -- 'chapter' | 'daily_task' | 'topup_order' | 'withdrawal_request' | 'platform_bonus' | null
  reference_id uuid,
  created_at timestamptz not null default now()
);

alter table public.transactions enable row level security;

create policy "users view their own transaction history"
  on public.transactions for select
  using (auth.uid() = user_id);

create policy "admins view all transactions"
  on public.transactions for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index transactions_pending_due_idx on public.transactions (available_at) where status = 'pending';

-- Không có policy insert/update cho role "authenticated" — mặc định deny.
-- Chỉ service role (bypass RLS) hoặc hàm security definer dưới đây được ghi.

-- p_status/p_available_at/p_related_transaction_id đều có default nên mọi
-- lời gọi cũ (signup_bonus lúc đăng ký, claim_daily_task, penalty route)
-- không cần đổi gì. p_status='pending' rẽ nhánh sang token_balance_pending
-- thay vì token_balance, và bỏ qua kiểm tra "đủ số dư" — 1 entry pending
-- luôn là 1 khoản cộng (doanh thu tác giả), không bao giờ là khoản trừ.
create function public.apply_transaction(
  p_user_id uuid,
  p_type public.transaction_type,
  p_amount integer,
  p_reference_type text default null,
  p_reference_id uuid default null,
  p_penalty_percent numeric default 0,
  p_status public.transaction_status default 'completed',
  p_available_at timestamptz default null,
  p_related_transaction_id uuid default null
) returns public.transactions as $$
declare
  v_new_balance integer;
  v_new_pending integer;
  v_row public.transactions;
begin
  if p_status = 'pending' then
    if p_amount <= 0 then
      raise exception 'Pending entries must be credits (amount > 0), got %', p_amount;
    end if;
    if p_available_at is null then
      raise exception 'p_available_at is required when p_status = pending';
    end if;

    update public.profiles
      set token_balance_pending = token_balance_pending + p_amount
      where id = p_user_id
      returning token_balance_pending into v_new_pending;

    if v_new_pending is null then
      raise exception 'User % not found', p_user_id;
    end if;

    select token_balance into v_new_balance from public.profiles where id = p_user_id;

    insert into public.transactions (
      user_id, type, amount, penalty_percent, balance_after, pending_balance_after,
      reference_type, reference_id, status, available_at, related_transaction_id
    )
    values (
      p_user_id, p_type, p_amount, p_penalty_percent, v_new_balance, v_new_pending,
      p_reference_type, p_reference_id, p_status, p_available_at, p_related_transaction_id
    )
    returning * into v_row;

    return v_row;
  end if;

  update public.profiles
    set token_balance = token_balance + p_amount
    where id = p_user_id
    returning token_balance into v_new_balance;

  if v_new_balance is null then
    raise exception 'User % not found', p_user_id;
  end if;
  if v_new_balance < 0 then
    raise exception 'Insufficient balance for user %', p_user_id;
  end if;

  insert into public.transactions (
    user_id, type, amount, penalty_percent, balance_after,
    reference_type, reference_id, status, related_transaction_id
  )
  values (
    p_user_id, p_type, p_amount, p_penalty_percent, v_new_balance,
    p_reference_type, p_reference_id, p_status, p_related_transaction_id
  )
  returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

-- p_user_id/p_type/p_amount trần, không tự kiểm auth.uid() — hàm ghi số
-- dư DUY NHẤT của toàn hệ thống, nghiêm trọng nhất nếu bị gọi trực tiếp.
-- Chỉ service_role gọi được. KHÔNG ghi danh sách tham số (chỉ tên hàm) —
-- an toàn vì tên này không bị overload, và tránh lệch chữ ký nếu chạy
-- migration ở project chưa cập nhật hết. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.apply_transaction from public, anon, authenticated;
grant execute on function public.apply_transaction to service_role;

-- Ví dụ gọi từ route /api/auth/register sau khi tạo user (dùng service role client):
--   await supabase.rpc('apply_transaction', {
--     p_user_id: newUser.id, p_type: 'signup_bonus', p_amount: 100,
--   });

-- ---------------------------------------------------------------------
-- 6b. Job chuyển pending -> available (chạy định kỳ, xem vercel.json +
-- src/app/api/wallet/cron/settle-pending)
-- ---------------------------------------------------------------------
-- Settle đúng 1 row, có row lock — 1 request đọc/hoàn tiền đúng entry này
-- (xem refund trong mark_withdrawal_result, phần 6d) không thể đụng job
-- này cùng lúc. Trả về null (không raise) nếu row hết hạn 'due' ngay lúc
-- lấy được lock, để hàm gọi theo batch dưới đây bỏ qua thay vì abort batch.
create function public.settle_pending_transaction(p_transaction_id uuid)
returns public.transactions as $$
declare
  v_txn public.transactions;
begin
  select * into v_txn from public.transactions where id = p_transaction_id for update;

  if v_txn is null or v_txn.status <> 'pending' or v_txn.available_at > now() then
    return null;
  end if;

  update public.profiles
    set token_balance = token_balance + v_txn.amount,
        token_balance_pending = token_balance_pending - v_txn.amount
    where id = v_txn.user_id;

  update public.transactions set status = 'available' where id = v_txn.id returning * into v_txn;

  return v_txn;
end;
$$ language plpgsql security definer;

create function public.settle_due_pending_transactions(p_limit integer default 500)
returns setof public.transactions as $$
declare
  v_id uuid;
  v_result public.transactions;
begin
  for v_id in
    select id from public.transactions
    where status = 'pending' and available_at <= now()
    order by available_at
    limit p_limit
  loop
    v_result := public.settle_pending_transaction(v_id);
    if v_result is not null then
      return next v_result;
    end if;
  end loop;
  return;
end;
$$ language plpgsql security definer;

-- Hàm nội bộ của cron (vercel.json + api/wallet/cron/settle-pending) —
-- không cần/không nên gọi từ client. Chỉ service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.settle_pending_transaction from public, anon, authenticated;
revoke execute on function public.settle_due_pending_transactions from public, anon, authenticated;
grant execute on function public.settle_pending_transaction to service_role;
grant execute on function public.settle_due_pending_transactions to service_role;

-- ---------------------------------------------------------------------
-- 6c. Nạp tiền — gateway-agnostic (chưa gắn cổng thanh toán thật)
-- ---------------------------------------------------------------------
create type public.deposit_status as enum ('pending', 'success', 'failed');

create table public.deposit_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  payment_gateway text not null, -- 'zalopay' | 'vnpay' | 'payos' | 'momo' | 'stub' — xem src/lib/wallet/deposit-service.ts
  gateway_order_id text not null,
  amount_vnd integer not null check (amount_vnd > 0),
  token_amount integer not null check (token_amount > 0),
  status public.deposit_status not null default 'pending',
  raw_payload jsonb,
  transaction_id uuid references public.transactions (id),
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  unique (payment_gateway, gateway_order_id)
);

alter table public.deposit_transactions enable row level security;

create policy "users view their own deposits"
  on public.deposit_transactions for select
  using (auth.uid() = user_id);

create policy "admins view all deposits"
  on public.deposit_transactions for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Không có policy insert/update — webhook handler ghi hoàn toàn qua service role.

-- ---------------------------------------------------------------------
-- 6d. Rút tiền
-- ---------------------------------------------------------------------
create type public.withdrawal_status as enum ('pending', 'processing', 'success', 'failed');

create table public.withdrawal_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  amount_tokens integer not null check (amount_tokens > 0),
  amount_vnd integer not null check (amount_vnd > 0), -- amount_tokens * TOKEN_TO_VND_RATE lúc tạo request
  bank_account_number text not null,
  bank_account_name text not null,
  bank_code text not null,
  status public.withdrawal_status not null default 'pending',
  payout_gateway_ref text,
  failure_reason text,
  transaction_id uuid not null references public.transactions (id),
  refund_transaction_id uuid references public.transactions (id),
  created_at timestamptz not null default now(),
  processed_at timestamptz
);

alter table public.withdrawal_requests enable row level security;

create policy "users view their own withdrawal requests"
  on public.withdrawal_requests for select
  using (auth.uid() = user_id);

create policy "admins view all withdrawal requests"
  on public.withdrawal_requests for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index withdrawal_requests_user_month_idx on public.withdrawal_requests (user_id, created_at);

-- Atomic: trừ token_balance (status='processing' — tiền đã ra khỏi số dư
-- khả dụng nhưng payout API chưa xác nhận) + tạo request, trong 1 lời gọi.
create function public.create_withdrawal_request(
  p_user_id uuid,
  p_amount_tokens integer,
  p_amount_vnd integer,
  p_bank_account_number text,
  p_bank_account_name text,
  p_bank_code text
) returns public.withdrawal_requests as $$
declare
  v_txn public.transactions;
  v_request public.withdrawal_requests;
begin
  v_txn := public.apply_transaction(
    p_user_id, 'withdrawal', -p_amount_tokens,
    'withdrawal_request', null, 0, 'processing'
  );

  insert into public.withdrawal_requests (
    user_id, amount_tokens, amount_vnd, bank_account_number, bank_account_name, bank_code, transaction_id, status
  )
  values (p_user_id, p_amount_tokens, p_amount_vnd, p_bank_account_number, p_bank_account_name, p_bank_code, v_txn.id, 'processing')
  returning * into v_request;

  update public.transactions set reference_id = v_request.id where id = v_txn.id;

  return v_request;
end;
$$ language plpgsql security definer;

-- p_user_id trần — nếu gọi được trực tiếp, user tự tạo yêu cầu rút tiền
-- TRỪ số dư NGƯỜI KHÁC, chuyển vào ngân hàng do MÌNH chỉ định. Chỉ
-- service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.create_withdrawal_request from public, anon, authenticated;
grant execute on function public.create_withdrawal_request to service_role;

-- Idempotent — no-op nếu request không còn 'processing' (đã được 1 lời
-- gọi callback trước đó xử lý), nhờ row lock + kiểm tra status ngay sau.
create function public.mark_withdrawal_result(
  p_request_id uuid,
  p_success boolean,
  p_gateway_ref text default null,
  p_failure_reason text default null
) returns public.withdrawal_requests as $$
declare
  v_request public.withdrawal_requests;
  v_refund public.transactions;
begin
  select * into v_request from public.withdrawal_requests where id = p_request_id for update;
  if v_request is null then
    raise exception 'Withdrawal request % not found', p_request_id;
  end if;

  if v_request.status <> 'processing' then
    return v_request;
  end if;

  if p_success then
    update public.transactions set status = 'completed' where id = v_request.transaction_id;
    update public.withdrawal_requests
      set status = 'success', payout_gateway_ref = p_gateway_ref, processed_at = now()
      where id = p_request_id
      returning * into v_request;
  else
    update public.transactions set status = 'failed' where id = v_request.transaction_id;

    -- Hoàn tiền = 1 entry ledger mới (append-only), không sửa entry gốc.
    v_refund := public.apply_transaction(
      v_request.user_id, 'refund', v_request.amount_tokens,
      'withdrawal_request', p_request_id, 0, 'completed', null, v_request.transaction_id
    );

    update public.withdrawal_requests
      set status = 'failed', failure_reason = p_failure_reason, refund_transaction_id = v_refund.id, processed_at = now()
      where id = p_request_id
      returning * into v_request;
  end if;

  return v_request;
end;
$$ language plpgsql security definer;

-- Idempotent theo status, nhưng KHÔNG kiểm người gọi có phải chủ request
-- hay không — nếu gọi được trực tiếp, user tự gọi p_success=false trên
-- request CỦA CHÍNH MÌNH (id tự xem được qua policy select) để tự tạo
-- hoàn tiền giả trong khi giao dịch rút tiền thật vẫn có thể được xử lý
-- song song ở gateway thật (double-dip). Chỉ service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.mark_withdrawal_result from public, anon, authenticated;
grant execute on function public.mark_withdrawal_result to service_role;

-- ---------------------------------------------------------------------
-- 6e. Mua chương (chia sẻ doanh thu tác giả) & thưởng nền tảng
-- ---------------------------------------------------------------------
create table public.purchase_transactions (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references auth.users (id) on delete cascade,
  author_id uuid not null references auth.users (id) on delete cascade,
  chapter_id uuid not null,
  amount integer not null check (amount > 0),
  author_share integer not null check (author_share >= 0),
  platform_share integer not null check (platform_share >= 0),
  debit_transaction_id uuid not null references public.transactions (id),
  credit_transaction_id uuid not null references public.transactions (id),
  created_at timestamptz not null default now(),
  check (author_share + platform_share = amount)
);

-- Chặn mua trùng 1 chương (2 request gần như đồng thời cùng qua được check
-- "đã mua chưa" ở tầng app) — xem
-- migrations/archive/20260909_add_purchase_transactions_unique_buyer_chapter.sql +
-- POST /api/chapters/[chapterId]/purchase (bắt lỗi 23505, coi như đã sở hữu).
create unique index if not exists purchase_transactions_buyer_chapter_key
  on public.purchase_transactions (buyer_id, chapter_id);

alter table public.purchase_transactions enable row level security;

create policy "buyers view their own purchases"
  on public.purchase_transactions for select
  using (auth.uid() = buyer_id);

create policy "authors view sales of their own content"
  on public.purchase_transactions for select
  using (auth.uid() = author_id);

create policy "admins view all purchases"
  on public.purchase_transactions for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Platform commission không đi qua ví ai — nó đã nằm trong tài khoản ngân
-- hàng công ty từ lúc buyer nạp tiền. Bảng này chỉ để báo cáo doanh thu.
create table public.platform_revenue_entries (
  id uuid primary key default gen_random_uuid(),
  purchase_transaction_id uuid not null references public.purchase_transactions (id),
  amount integer not null check (amount >= 0),
  created_at timestamptz not null default now()
);

alter table public.platform_revenue_entries enable row level security;

create policy "admins view platform revenue"
  on public.platform_revenue_entries for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- 1 lời gọi, 1 DB transaction: trừ buyer, cộng pending cho author (bắt đầu
-- tính hold period), ghi platform commission, link 2 chiều.
create function public.create_purchase(
  p_buyer_id uuid,
  p_author_id uuid,
  p_chapter_id uuid,
  p_amount integer,
  p_author_share integer,
  p_platform_share integer,
  p_hold_days integer
) returns public.purchase_transactions as $$
declare
  v_debit public.transactions;
  v_credit public.transactions;
  v_purchase public.purchase_transactions;
  v_available_at timestamptz := now() + (p_hold_days || ' days')::interval;
begin
  if p_author_share + p_platform_share <> p_amount then
    raise exception 'author_share (%) + platform_share (%) must equal amount (%)', p_author_share, p_platform_share, p_amount;
  end if;

  v_debit := public.apply_transaction(p_buyer_id, 'purchase_chapter', -p_amount, 'chapter', p_chapter_id);

  v_credit := public.apply_transaction(
    p_author_id, 'purchase_credit', p_author_share, 'chapter', p_chapter_id,
    0, 'pending', v_available_at, v_debit.id
  );

  update public.transactions set related_transaction_id = v_credit.id where id = v_debit.id;

  insert into public.purchase_transactions (
    buyer_id, author_id, chapter_id, amount, author_share, platform_share,
    debit_transaction_id, credit_transaction_id
  )
  values (p_buyer_id, p_author_id, p_chapter_id, p_amount, p_author_share, p_platform_share, v_debit.id, v_credit.id)
  returning * into v_purchase;

  insert into public.platform_revenue_entries (purchase_transaction_id, amount)
  values (v_purchase.id, p_platform_share);

  return v_purchase;
end;
$$ language plpgsql security definer;

-- buyer_id/author_id trần, không tự kiểm auth.uid() — nếu gọi được trực
-- tiếp, user tự đặt author_id = mình, buyer_id = NGƯỜI KHÁC để trừ tiền
-- người khác, cộng doanh thu cho mình mà không cần mua gì. Chỉ
-- service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.create_purchase from public, anon, authenticated;
grant execute on function public.create_purchase to service_role;

-- Thưởng cuộc thi / bonus công ty — quỹ công ty, không hold, không trừ
-- token của ai. Audit trail (ai duyệt, vì sao) nằm ở bảng riêng dưới đây,
-- không lẫn vào doanh thu chia sẻ tác giả khi báo cáo tài chính.
create table public.platform_bonus_grants (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.transactions (id),
  recipient_id uuid not null references auth.users (id) on delete cascade,
  granted_by uuid not null references auth.users (id),
  reason text not null,
  created_at timestamptz not null default now()
);

alter table public.platform_bonus_grants enable row level security;

create policy "recipients view their own bonus grants"
  on public.platform_bonus_grants for select
  using (auth.uid() = recipient_id);

create policy "admins view all bonus grants"
  on public.platform_bonus_grants for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- p_admin_id được kiểm tra role NGAY TRONG hàm (defense in depth) — route
-- handler phải gate theo session trước, nhưng vì đây là security definer
-- và gọi được qua service role (bypass RLS hoàn toàn), check không thể chỉ
-- nằm ở RLS.
create function public.grant_platform_bonus(
  p_admin_id uuid,
  p_recipient_id uuid,
  p_amount integer,
  p_reason text
) returns public.transactions as $$
declare
  v_txn public.transactions;
begin
  if p_amount <= 0 then
    raise exception 'Bonus amount must be positive, got %', p_amount;
  end if;
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'User % is not authorized to grant platform bonuses', p_admin_id;
  end if;

  v_txn := public.apply_transaction(p_recipient_id, 'platform_bonus', p_amount, 'platform_bonus', null);

  insert into public.platform_bonus_grants (transaction_id, recipient_id, granted_by, reason)
  values (v_txn.id, p_recipient_id, p_admin_id, p_reason);

  update public.transactions set reference_id = (
    select id from public.platform_bonus_grants where transaction_id = v_txn.id
  ) where id = v_txn.id;

  return v_txn;
end;
$$ language plpgsql security definer;

-- Check role bên trong hàm dựa vào p_admin_id (THAM SỐ), KHÔNG dựa vào
-- auth.uid() của người gọi thật — nếu gọi được trực tiếp, truyền
-- p_admin_id = id của 1 admin thật (tra được qua author_public_profiles/
-- byline) là qua được check, tự thưởng bất kỳ số token cho bất kỳ ai.
-- REVOKE dưới đây chặn được đường gọi trực tiếp; check lỗi thiết kế dựa
-- theo tham số vẫn còn nếu sau này có endpoint khác gọi hàm này mà không
-- tự resolve p_admin_id từ session — xem note trong migration. Chỉ
-- service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.grant_platform_bonus from public, anon, authenticated;
grant execute on function public.grant_platform_bonus to service_role;

create index if not exists transactions_user_created_idx
  on public.transactions (user_id, created_at desc);

create index if not exists purchase_transactions_chapter_idx
  on public.purchase_transactions (chapter_id);

-- Admin wallet exposure (20261022_admin_wallet_exposure.sql)
create or replace function public.admin_wallet_exposure(
  p_search text default '', p_page integer default 1, p_page_size integer default 25
) returns jsonb
language sql stable security definer set search_path = public
as $$
  with withdrawals as (
    select user_id, sum(amount_tokens) as tokens, sum(amount_vnd) as vnd
    from public.withdrawal_requests where status = 'processing' group by user_id
  ), owners as (
    select p.id, p.username, p.nickname,
      p.token_balance as available, p.token_balance_pending as pending,
      coalesce(w.tokens, 0) as processing, coalesce(w.vnd, 0) as processing_vnd
    from public.profiles p left join withdrawals w on w.user_id = p.id
  ), filtered as (
    select * from owners
    where coalesce(username, '') ilike '%' || p_search || '%'
       or coalesce(nickname, '') ilike '%' || p_search || '%'
       or id::text = p_search
  ), page_rows as (
    select * from filtered order by (available::bigint + pending + processing) desc, id
    limit greatest(1, least(p_page_size, 100))
    offset (greatest(1, p_page)::bigint - 1) * greatest(1, least(p_page_size, 100))
  )
  select jsonb_build_object(
    'asOf', statement_timestamp(),
    'available', (select coalesce(sum(available), 0) from owners),
    'pending', (select coalesce(sum(pending), 0) from owners),
    -- Aggregate requests directly so even an orphaned request cannot disappear.
    'processing', (select coalesce(sum(tokens), 0) from withdrawals),
    'processingVnd', (select coalesce(sum(vnd), 0) from withdrawals),
    'userCount', (select count(*) from filtered),
    'users', coalesce((select jsonb_agg(to_jsonb(r) order by (r.available::bigint + r.pending + r.processing) desc, r.id) from page_rows r), '[]'::jsonb)
  );
$$;
revoke execute on function public.admin_wallet_exposure(text, integer, integer) from public, anon, authenticated;
grant execute on function public.admin_wallet_exposure(text, integer, integer) to service_role;

-- Manual treasury and bank reconciliation (20261023_admin_treasury.sql)
create table if not exists public.treasury_snapshots (
  id uuid primary key,
  balance_vnd bigint not null check (balance_vnd between 0 and 1000000000000),
  fee_buffer_vnd bigint not null default 0 check (fee_buffer_vnd between 0 and 1000000000000),
  as_of timestamptz not null,
  note text not null check (length(note) between 1 and 1000),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check (as_of <= created_at + interval '5 minutes')
);
create table if not exists public.treasury_bank_entries (
  id uuid primary key default gen_random_uuid(),
  source text not null check (length(source) between 1 and 80),
  external_id text not null check (length(external_id) between 1 and 120),
  direction text not null check (direction in ('in', 'out')),
  amount_vnd bigint not null check (amount_vnd between 1 and 1000000000000),
  fee_vnd bigint not null default 0 check (fee_vnd between 0 and 1000000000000),
  occurred_at timestamptz not null,
  reference_type text check (reference_type in ('deposit', 'withdrawal')),
  reference_id uuid,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  unique(source, external_id),
  check ((reference_type is null) = (reference_id is null)),
  check (occurred_at <= created_at + interval '5 minutes')
);
-- Re-linking preserves the original statement and every prior assignment.
create table if not exists public.treasury_reconciliation_links (
  id bigint generated always as identity primary key,
  bank_entry_id uuid not null references public.treasury_bank_entries(id),
  reference_type text check (reference_type in ('deposit', 'withdrawal')),
  reference_id uuid,
  note text not null check (length(note) between 1 and 1000),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  check ((reference_type is null) = (reference_id is null))
);
alter table public.treasury_snapshots enable row level security;
alter table public.treasury_bank_entries enable row level security;
alter table public.treasury_reconciliation_links enable row level security;
revoke all on public.treasury_snapshots, public.treasury_bank_entries, public.treasury_reconciliation_links from public, anon, authenticated, service_role;
grant select, insert on public.treasury_snapshots, public.treasury_bank_entries, public.treasury_reconciliation_links to service_role;
grant usage, select on sequence public.treasury_reconciliation_links_id_seq to service_role;
create index if not exists treasury_snapshot_as_of_idx on public.treasury_snapshots(as_of desc, created_at desc);
create index if not exists treasury_links_entry_idx on public.treasury_reconciliation_links(bank_entry_id, id desc);
create index if not exists treasury_bank_occurred_idx on public.treasury_bank_entries(occurred_at desc, id);

create or replace function public.admin_import_bank_entries(p_source text, p_entries jsonb, p_actor uuid)
returns integer language plpgsql security definer set search_path = public
as $$
declare inserted_count integer;
begin
  if not exists(select 1 from public.profiles where id = p_actor and role in ('admin', 'super_admin')) then
    raise exception 'Admin required';
  end if;
  if jsonb_typeof(p_entries) <> 'array' or jsonb_array_length(p_entries) not between 1 and 200 then
    raise exception 'Expected 1-200 entries';
  end if;
  -- Serialize imports per bank source: a retry cannot silently overwrite evidence.
  perform pg_advisory_xact_lock(hashtextextended(p_source, 0));
  if exists (
    select 1 from jsonb_to_recordset(p_entries) as r(external_id text, direction text, amount_vnd bigint, fee_vnd bigint, occurred_at timestamptz, reference_type text, reference_id uuid)
    join public.treasury_bank_entries b on b.source = p_source and b.external_id = r.external_id
    where (b.direction, b.amount_vnd, b.fee_vnd, b.occurred_at, b.reference_type, b.reference_id)
      is distinct from (r.direction, r.amount_vnd, r.fee_vnd, r.occurred_at, r.reference_type, r.reference_id)
  ) then raise exception 'Bank entry conflicts with existing evidence' using hint = 'bank_entry_conflict'; end if;
  insert into public.treasury_bank_entries(source, external_id, direction, amount_vnd, fee_vnd, occurred_at, reference_type, reference_id, created_by)
    select p_source, r.external_id, r.direction, r.amount_vnd, r.fee_vnd, r.occurred_at, r.reference_type, r.reference_id, p_actor
    from jsonb_to_recordset(p_entries) as r(external_id text, direction text, amount_vnd bigint, fee_vnd bigint, occurred_at timestamptz, reference_type text, reference_id uuid)
    on conflict(source, external_id) do nothing;
  get diagnostics inserted_count = row_count;
  return inserted_count;
end;
$$;
revoke execute on function public.admin_import_bank_entries(text, jsonb, uuid) from public, anon, authenticated;
grant execute on function public.admin_import_bank_entries(text, jsonb, uuid) to service_role;

create or replace function public.admin_treasury_report(p_page integer default 1)
returns jsonb language sql stable security definer set search_path = public
as $$
  with effective as (
    select b.*,
      case when l.id is not null then l.reference_type else b.reference_type end as linked_type,
      case when l.id is not null then l.reference_id else b.reference_id end as linked_id
    from public.treasury_bank_entries b
    left join lateral (
      select * from public.treasury_reconciliation_links where bank_entry_id = b.id order by id desc limit 1
    ) l on true
  ), counted as (
    select e.*, count(*) over (partition by linked_type, linked_id) as reference_count from effective e
  ), compared as (
    select c.*,
      case when linked_type = 'deposit' then d.amount_vnd else w.amount_vnd end as expected_vnd,
      case when linked_type = 'deposit' then d.status::text else w.status::text end as internal_status,
      case
        when linked_id is null then 'unlinked'
        when reference_count > 1 then 'duplicate_reference'
        when (linked_type = 'deposit' and d.id is null) or (linked_type = 'withdrawal' and w.id is null) then 'missing_reference'
        when (linked_type = 'deposit' and direction <> 'in') or (linked_type = 'withdrawal' and direction <> 'out') then 'direction_mismatch'
        when c.amount_vnd <> case when linked_type = 'deposit' then d.amount_vnd else w.amount_vnd end then 'amount_mismatch'
        when case when linked_type = 'deposit' then d.status::text else w.status::text end <> 'success' then 'internal_pending'
        else 'matched'
      end as reconciliation_status
    from counted c
    left join public.deposit_transactions d on c.linked_type = 'deposit' and d.id = c.linked_id
    left join public.withdrawal_requests w on c.linked_type = 'withdrawal' and w.id = c.linked_id
  ), unseen as (
    select 'deposit'::text as reference_type, d.id as reference_id, d.amount_vnd, d.processed_at
    from public.deposit_transactions d where d.status = 'success'
      and not exists (select 1 from effective e where e.linked_type = 'deposit' and e.linked_id = d.id)
    union all
    select 'withdrawal', w.id, w.amount_vnd, w.processed_at
    from public.withdrawal_requests w where w.status = 'success'
      and not exists (select 1 from effective e where e.linked_type = 'withdrawal' and e.linked_id = w.id)
  ), paged as (
    select * from compared order by occurred_at desc, id
    limit 25 offset (greatest(1, p_page)::bigint - 1) * 25
  )
  select jsonb_build_object(
    'asOf', statement_timestamp(),
    'snapshot', (select to_jsonb(s) from public.treasury_snapshots s order by as_of desc, created_at desc, id desc limit 1),
    'history', coalesce((select jsonb_agg(to_jsonb(s)) from (select * from public.treasury_snapshots order by as_of desc, created_at desc, id desc limit 5) s), '[]'::jsonb),
    'entryCount', (select count(*) from compared),
    'matchedCount', (select count(*) from compared where reconciliation_status = 'matched'),
    'unresolvedCount', (select count(*) from compared where reconciliation_status <> 'matched'),
    'importedFeesVnd', (select coalesce(sum(fee_vnd), 0) from compared),
    'unseenCount', (select count(*) from unseen),
    'unseen', coalesce((select jsonb_agg(to_jsonb(u)) from (select * from unseen order by processed_at desc nulls last, reference_id limit 10) u), '[]'::jsonb),
    'entries', coalesce((select jsonb_agg(to_jsonb(p) order by occurred_at desc, id) from paged p), '[]'::jsonb)
  );
$$;
revoke execute on function public.admin_treasury_report(integer) from public, anon, authenticated;
grant execute on function public.admin_treasury_report(integer) to service_role;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/05_quests_and_achievements.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 05 — Nhiệm vụ & thành tựu  (05_quests_and_achievements.sql)
-- =======================================================================
-- Phạm vi: Nhiệm vụ hàng ngày, Quest System (taxonomy, pool mẫu, nhiệm vụ
-- ẩn, reset, streak + mốc thưởng, cứu streak, quest pool ngày), hạ tầng
-- Python quest_generation_jobs, gate for_role, thành tựu.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     task_templates, user_daily_tasks, quest_examples_pool, hidden_quests,
--     user_hidden_quest_progress, quest_reset_events, streak_milestones,
--     user_streak_milestone_claims, user_quest_pool, quest_generation_jobs,
--     achievement_templates, user_achievements, author_writing_goals,
--     author_daily_words, chapter_word_marks, chapter_versions
--   Hàm:
--     increment_task_progress, set_task_progress, claim_daily_task,
--     complete_hidden_quest, enforce_quest_streak_authority,
--     claim_streak_milestone, sync_reading_streak,
--     rescue_streak_with_tokens, create_quest_pool_for_today,
--     reset_quest_pool_slot, sync_user_achievements, chapter_word_count,
--     record_chapter_words, snapshot_chapter_version
--   Thêm cột vào bảng của file trước:
--     profiles.{current_quest_streak, streak_updated_at,
--     streak_rest_days_banked, streak_at_risk_since}
--
-- Gộp từ migration (migrations/archive/):
--   20260827_add_hidden_quests.sql, 20260827_add_quest_examples_pool.sql,
--   20260827_add_quest_reset_events.sql,
--   20260827_add_quest_reward_transaction_type.sql,
--   20260827_add_quest_streak_to_profiles.sql,
--   20260827_add_streak_bonus_transaction_type.sql,
--   20260827_add_streak_milestones.sql,
--   20260827_add_streak_rescue_transaction_type.sql,
--   20260827_add_streak_sync_functions.sql,
--   20260827_extend_task_templates_for_quests.sql,
--   20260827_restrict_sensitive_rpc_execute_grants.sql,
--   20260828_add_quest_generation_jobs.sql,
--   20260828_add_user_quest_pool.sql,
--   20260908_add_achievement_bonus_transaction_type.sql,
--   20260908_add_achievements.sql,
--   20260908_add_task_template_role_gating.sql,
--   20260917_add_reading_event_log.sql,
--   20260918_add_streak_quests_and_time_windows.sql,
--   20260919_add_bookmark_and_tag_achievements.sql,
--   20260919_add_characters.sql,
--   20260919_add_reading_behavior_achievements.sql,
--   20260927_add_contest_quests.sql
--   + migrations/20261009_author_daily_words.sql
--   + migrations/20261009_chapter_versions.sql
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql, 03_reading.sql, 04_wallet_and_payments.sql
-- Tham chiếu tới file SAU chỉ nằm trong thân hàm plpgsql (bind lúc chạy,
-- không cần khi tạo): 07_design.sql, 08_audio.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 7. Nhiệm vụ hàng ngày
-- ---------------------------------------------------------------------
create table public.task_templates (
  id uuid primary key default gen_random_uuid(),
  code text unique not null, -- vd 'read_3_chapters', dùng để logic app nhận diện
  title text not null,
  description text,
  target_count integer not null default 1,
  reward_tokens integer not null default 0,
  active boolean not null default true
);

alter table public.task_templates enable row level security;

-- Đây là định nghĩa nhiệm vụ (không phải dữ liệu riêng tư của ai), nên cho
-- mọi người đã đăng nhập đọc — cần thiết để hiện danh sách nhiệm vụ trong
-- app. Chỉ admin mới được thêm/sửa/xoá loại nhiệm vụ.
create policy "authenticated users can view active task templates"
  on public.task_templates for select
  to authenticated
  using (active);

create policy "admins manage task templates"
  on public.task_templates for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create table public.user_daily_tasks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  template_id uuid not null references public.task_templates (id) on delete cascade,
  task_date date not null default current_date,
  progress integer not null default 0,
  completed boolean not null default false,
  claimed boolean not null default false,
  created_at timestamptz not null default now(),
  unique (user_id, template_id, task_date)
);

alter table public.user_daily_tasks enable row level security;

create policy "users view their own daily tasks"
  on public.user_daily_tasks for select
  using (auth.uid() = user_id);

-- Không cho user tự update completed/claimed trực tiếp — đi qua 2 hàm dưới.

-- Gọi khi user có hành động liên quan (đọc xong 1 chương, v.v.) — tự tạo
-- dòng nhiệm vụ hôm nay nếu chưa có (lazy-create, không cần chờ cron),
-- cộng dồn progress, tự đánh dấu completed khi đủ target_count.
create function public.increment_task_progress(p_user_id uuid, p_task_code text, p_amount integer default 1)
returns public.user_daily_tasks as $$
declare
  v_template public.task_templates;
  v_row public.user_daily_tasks;
begin
  select * into v_template from public.task_templates where code = p_task_code and active;
  if v_template is null then
    raise exception 'Unknown or inactive task code: %', p_task_code;
  end if;

  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, v_template.id, current_date)
  on conflict (user_id, template_id, task_date) do nothing;

  update public.user_daily_tasks
    set progress = least(progress + p_amount, v_template.target_count),
        completed = (progress + p_amount) >= v_template.target_count
    where user_id = p_user_id and template_id = v_template.id and task_date = current_date
    returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

-- p_user_id trần — nếu gọi được trực tiếp, user tự ghi/hoàn thành tiến
-- trình nhiệm vụ hàng ngày của NGƯỜI KHÁC. Chỉ service_role gọi được. Xem
-- migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.increment_task_progress from public, anon, authenticated;
grant execute on function public.increment_task_progress to service_role;

-- Gọi khi "tiến trình" thật ra là 1 trạng thái ngoài (vd streak hiện tại),
-- không phải số lần hành động trong ngày — GHI ĐÈ progress thay vì cộng
-- dồn như increment_task_progress ở trên. An toàn overwrite trong cùng 1
-- ngày vì nguồn trạng thái (sync_reading_streak) không giảm giữa ngày. Xem
-- migrations/archive/20260918_add_streak_quests_and_time_windows.sql.
create function public.set_task_progress(p_user_id uuid, p_task_code text, p_progress integer)
returns public.user_daily_tasks as $$
declare
  v_template public.task_templates;
  v_row public.user_daily_tasks;
begin
  select * into v_template from public.task_templates where code = p_task_code and active;
  if v_template is null then
    raise exception 'Unknown or inactive task code: %', p_task_code;
  end if;

  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, v_template.id, current_date)
  on conflict (user_id, template_id, task_date) do nothing;

  update public.user_daily_tasks
    set progress = least(greatest(p_progress, 0), v_template.target_count),
        completed = p_progress >= v_template.target_count
    where user_id = p_user_id and template_id = v_template.id and task_date = current_date
    returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.set_task_progress from public, anon, authenticated;
grant execute on function public.set_task_progress to service_role;

-- Gọi khi user bấm "nhận thưởng" trên UI — kiểm tra đã hoàn thành & chưa
-- nhận trước khi cộng token, tránh nhận thưởng 2 lần.
create function public.claim_daily_task(p_user_id uuid, p_task_id uuid)
returns public.transactions as $$
declare
  v_task public.user_daily_tasks;
  v_template public.task_templates;
begin
  select * into v_task from public.user_daily_tasks where id = p_task_id and user_id = p_user_id;
  if v_task is null then
    raise exception 'Task not found';
  end if;
  if not v_task.completed then
    raise exception 'Task not completed yet';
  end if;
  if v_task.claimed then
    raise exception 'Task already claimed';
  end if;

  select * into v_template from public.task_templates where id = v_task.template_id;

  update public.user_daily_tasks set claimed = true where id = p_task_id;

  return public.apply_transaction(p_user_id, 'daily_task_reward', v_template.reward_tokens, 'daily_task', p_task_id);
end;
$$ language plpgsql security definer;

-- p_user_id trần — mức hại thấp hơn các hàm khác ở trên (chỉ cho phép
-- ép claim thưởng CỦA NGƯỜI KHÁC, tiền vẫn về đúng người đó, không bị
-- cướp), nhưng vẫn không nên gọi trực tiếp từ client. Chỉ service_role
-- gọi được. Xem migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
revoke execute on function public.claim_daily_task from public, anon, authenticated;
grant execute on function public.claim_daily_task to service_role;

-- Tuỳ chọn: nếu muốn nhiệm vụ được TẠO SẴN cho mọi user lúc 0h (thay vì
-- lazy-create ở lần hành động đầu tiên trong ngày — cách trên đã đủ dùng,
-- phần này chỉ cần nếu bạn muốn hiện danh sách nhiệm vụ "trống, chưa làm"
-- ngay khi user mở app buổi sáng mà chưa hành động gì):
--
-- select cron.schedule('generate-daily-tasks', '0 0 * * *', $$
--   insert into public.user_daily_tasks (user_id, template_id, task_date)
--   select p.id, t.id, current_date
--   from public.profiles p cross join public.task_templates t
--   where t.active
--   on conflict (user_id, template_id, task_date) do nothing;
-- $$);
--
-- Cần bật extension pg_cron trước (Database → Extensions trong Supabase
-- dashboard), và cân nhắc chi phí insert nếu số lượng user lớn.

-- ---------------------------------------------------------------------
-- 10. Hệ thống Nhiệm vụ Vịnh (Quest System)
-- ---------------------------------------------------------------------
-- Quest system KHÔNG tạo bảng system_quests/user_quest_progress riêng —
-- task_templates + user_daily_tasks (phần 7) đã làm đúng việc đó. Chỉ mở
-- rộng cặp bảng cũ + apply_transaction() (phần 6) làm đường ghi thưởng
-- duy nhất, KHÔNG có ledger riêng cho quest.

-- --- 10a. Mở rộng task_templates cho taxonomy quest. quest_type NULL =
-- nhiệm vụ hàng ngày cũ, không thuộc Quest System. Xem
-- migrations/archive/20260827_extend_task_templates_for_quests.sql. ---
alter table public.task_templates add column quest_type text;

alter table public.task_templates
  add constraint task_templates_quest_type_check
  check (quest_type is null or quest_type in (
    'discovery', 'engagement', 'lore_hunt', 'cross_compare', 'prediction', 'topup'
  ));

-- Vị trí neo trong chương — {chapter_id, paragraph_index, char_start,
-- char_end}. paragraph_index KHÔNG phải FK (chapters.content là 1 cột
-- text, không có bảng paragraph) — chỉ số tính phía client lúc render.
alter table public.task_templates add column chapter_ref jsonb;

alter table public.task_templates add column genre text;

alter table public.task_templates add column author_id uuid references auth.users (id);

alter table public.task_templates add column generated_by text not null default 'manual';

alter table public.task_templates add column quality_flag text;

alter table public.task_templates add column similarity_to_pool_score double precision;

alter table public.task_templates
  add constraint task_templates_similarity_score_check
  check (similarity_to_pool_score is null or similarity_to_pool_score between 0 and 1);

alter table public.task_templates add column auto_flag_reason text;

-- Track lượt reset — lịch sử chi tiết ở quest_reset_events (10e).
alter table public.user_daily_tasks add column reset_count integer not null default 0;

alter table public.user_daily_tasks
  add constraint user_daily_tasks_reset_count_check check (reset_count >= 0);

-- --- 10b. quest_examples_pool — pool mẫu thủ công, few-shot cho AI sinh
-- quest (Phase 2+). Bảng mới, không có tương đương cũ. Xem
-- migrations/archive/20260827_add_quest_examples_pool.sql. ---
create table public.quest_examples_pool (
  id uuid primary key default gen_random_uuid(),
  quest_type text not null check (quest_type in (
    'discovery', 'engagement', 'lore_hunt', 'cross_compare', 'prediction', 'topup'
  )),
  content text not null,
  genre text,
  -- 'good' | 'bad_counterexample' — pool phải có cả 2 loại cho mỗi
  -- (quest_type, genre), enforce ở quy trình soạn pool, không phải CHECK.
  example_quality text not null check (example_quality in ('good', 'bad_counterexample')),
  spoiler_risk text not null default 'low' check (spoiler_risk in ('low', 'medium', 'high')),
  version integer not null default 1,
  added_by uuid not null references auth.users (id),
  created_at timestamptz not null default now()
);

create index quest_examples_pool_type_genre_idx
  on public.quest_examples_pool (quest_type, genre);

alter table public.quest_examples_pool enable row level security;

-- Admin-only — Python service đọc qua service role, client không cần
-- SELECT trực tiếp.
create policy "admins manage quest examples pool"
  on public.quest_examples_pool for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')))
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- --- 10c. hidden_quests — nhiệm vụ ẩn theo campaign, KHÔNG nằm trong
-- random pool hàng ngày. reward_tokens là số CỐ ĐỊNH admin tự nhập lúc
-- soạn campaign — KHÔNG qua 1 bảng "reward_rules" chung, và KHÔNG cộng
-- streak bonus (streak bonus tách bạch hoàn toàn, xem 10i/10j). Kèm
-- user_hidden_quest_progress riêng (KHÔNG dùng chung user_daily_tasks —
-- campaign theo khoảng thời gian, không theo nhịp ngày). Xem
-- migrations/archive/20260827_add_hidden_quests.sql. ---
create table public.hidden_quests (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  -- Điều kiện mở khoá tự định nghĩa theo campaign — kiểm ở tầng app, shape
  -- thay đổi theo từng campaign nên không CHECK cứng.
  unlock_condition jsonb not null,
  reward_tokens integer not null check (reward_tokens >= 0),
  campaign_name text not null,
  active_from timestamptz not null,
  active_to timestamptz not null check (active_to > active_from),
  created_by uuid not null references auth.users (id),
  created_at timestamptz not null default now()
);

create index hidden_quests_active_window_idx on public.hidden_quests (active_from, active_to);

alter table public.hidden_quests enable row level security;

-- Admin-only select — client chỉ biết hidden_quests đã mở khoá qua 1 API
-- route (service role, kiểm unlock_condition ở tầng app), không query
-- thẳng bảng gốc bằng anon key.
create policy "admins manage hidden quests"
  on public.hidden_quests for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')))
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create table public.user_hidden_quest_progress (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  hidden_quest_id uuid not null references public.hidden_quests (id) on delete cascade,
  status text not null default 'in_progress' check (status in ('in_progress', 'completed')),
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, hidden_quest_id)
);

alter table public.user_hidden_quest_progress enable row level security;

create policy "users view their own hidden quest progress"
  on public.user_hidden_quest_progress for select
  using (auth.uid() = user_id);

create policy "admins view all hidden quest progress"
  on public.user_hidden_quest_progress for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Không có policy insert/update cho "authenticated" — hoàn thành phải đi
-- qua hàm dưới đây (reward engine tự kiểm unlock_condition ở tầng app
-- TRƯỚC khi gọi — hàm này không tự validate shape jsonb đó, chỉ đảm bảo
-- atomic + chống thưởng 2 lần).
create function public.complete_hidden_quest(p_user_id uuid, p_hidden_quest_id uuid)
returns public.transactions as $$
declare
  v_quest public.hidden_quests;
  v_txn public.transactions;
  v_row_id uuid;
begin
  select * into v_quest from public.hidden_quests where id = p_hidden_quest_id;
  if v_quest is null then
    raise exception 'Hidden quest not found';
  end if;

  if now() < v_quest.active_from or now() > v_quest.active_to then
    raise exception 'Hidden quest % is not currently active', p_hidden_quest_id;
  end if;

  insert into public.user_hidden_quest_progress (user_id, hidden_quest_id, status, completed_at)
  values (p_user_id, p_hidden_quest_id, 'completed', now())
  on conflict (user_id, hidden_quest_id) do nothing
  returning id into v_row_id;

  if v_row_id is null then
    update public.user_hidden_quest_progress
      set status = 'completed', completed_at = now()
      where user_id = p_user_id and hidden_quest_id = p_hidden_quest_id and status <> 'completed'
      returning id into v_row_id;

    if v_row_id is null then
      raise exception 'Hidden quest already completed';
    end if;
  end if;

  v_txn := public.apply_transaction(p_user_id, 'quest_reward', v_quest.reward_tokens, 'quest', p_hidden_quest_id);
  return v_txn;
end;
$$ language plpgsql security definer;

-- p_user_id là tham số trần — chỉ service_role gọi được (xem lý do đầy
-- đủ ở 10k).
revoke execute on function public.complete_hidden_quest from public, anon, authenticated;
grant execute on function public.complete_hidden_quest to service_role;

-- --- 10d. quest_reset_events — lịch sử chi tiết reset (loại quest bị
-- reset, quest thay thế, tần suất theo user) — hành vi né tránh cũng là
-- dữ liệu cần track, không chỉ hành vi hoàn thành. Xem
-- migrations/archive/20260827_add_quest_reset_events.sql. ---
create table public.quest_reset_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  -- Polymorphic: task_templates.id hoặc hidden_quests.id, phân biệt qua
  -- quest_source. Không FK — cùng pattern purchase_transactions.chapter_id
  -- (phần 6e).
  quest_id uuid not null,
  quest_source text not null check (quest_source in ('task_template', 'hidden_quest')),
  replaced_by_quest_id uuid,
  created_at timestamptz not null default now()
);

create index quest_reset_events_user_id_idx on public.quest_reset_events (user_id, created_at);
create index quest_reset_events_quest_idx on public.quest_reset_events (quest_id, quest_source);

alter table public.quest_reset_events enable row level security;

create policy "users view their own quest reset events"
  on public.quest_reset_events for select
  using (auth.uid() = user_id);

create policy "admins view all quest reset events"
  on public.quest_reset_events for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- --- 10g. Thưởng quest — thêm loại giao dịch, KHÔNG có ledger riêng.
-- Reward engine (service layer) đọc trực tiếp task_templates.reward_tokens
-- (nhiệm vụ hàng ngày/rotate, mức cố định) hoặc hidden_quests.reward_tokens
-- (campaign, admin tự nhập) rồi gọi apply_transaction() — reference_type =
-- 'quest', reference_id = task_templates.id hoặc hidden_quests.id. KHÔNG
-- có bảng "reward_rules" chung — cả 2 nguồn đều tự giữ số token cố định
-- ngay trên bảng định nghĩa quest của mình, không tra qua bảng nào khác,
-- và KHÔNG cộng streak bonus (streak bonus tách bạch hoàn toàn, xem 10i).
-- Xem migrations/archive/20260827_add_quest_reward_transaction_type.sql. ---
alter type public.transaction_type add value if not exists 'quest_reward';

-- --- 10h. Streak — lưu sẵn trên profiles (đọc thường xuyên, ghi ít),
-- bảo vệ trigger giống role/cccd_verified (phần 5). Kèm 2 cột phục vụ
-- luật nghỉ/cứu streak (chốt qua trao đổi trực tiếp, không có trong bản
-- phác spec gốc) — chi tiết luật ở 10l. Xem
-- migrations/archive/20260827_add_quest_streak_to_profiles.sql. ---
alter table public.profiles add column current_quest_streak integer not null default 0;
alter table public.profiles add column streak_updated_at date;
-- Kho "thẻ nghỉ" tích lũy — xem công thức tích luỹ/trần ở sync_reading_streak() (10l).
alter table public.profiles add column streak_rest_days_banked integer not null default 0;
-- Mốc bắt đầu ân hạn khi lỡ 1 ngày và hết thẻ nghỉ — NULL = đang khoẻ mạnh.
alter table public.profiles add column streak_at_risk_since timestamptz;

alter table public.profiles
  add constraint profiles_current_quest_streak_check check (current_quest_streak >= 0);

alter table public.profiles
  add constraint profiles_streak_rest_days_banked_check check (streak_rest_days_banked >= 0);

create function public.enforce_quest_streak_authority()
returns trigger as $$
begin
  if new.current_quest_streak is distinct from old.current_quest_streak
     or new.streak_updated_at is distinct from old.streak_updated_at
     or new.streak_rest_days_banked is distinct from old.streak_rest_days_banked
     or new.streak_at_risk_since is distinct from old.streak_at_risk_since then
    if auth.uid() is not null and not exists (
      select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')
    ) then
      raise exception 'streak columns can only be set by a trusted server context or an admin';
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer;

create trigger enforce_quest_streak_authority
  before update on public.profiles
  for each row execute function public.enforce_quest_streak_authority();

-- --- 10i. streak_bonus — loại giao dịch riêng cho thưởng mốc streak,
-- TÁCH khỏi 'quest_reward' (10g) vì bản chất khác: không gắn với 1 quest
-- cụ thể nào, chỉ gắn với chuỗi ngày đọc liên tục. Xem
-- migrations/archive/20260827_add_streak_bonus_transaction_type.sql. ---
alter type public.transaction_type add value if not exists 'streak_bonus';

-- --- 10j. streak_milestones — mốc thưởng đọc-liên-tục kiểu Duolingo,
-- định nghĩa 1 lần (7/14/30/60 ngày...), thưởng CỐ ĐỊNH của riêng mốc đó
-- — KHÔNG liên quan/không cộng-nhân vào công thức thưởng của task_template
-- hay hidden_quest (10c, 10g). profiles.current_quest_streak (10h) chỉ
-- lưu số ngày hiện tại — bảng này định nghĩa CÁC MỐC, không lưu tiến
-- trình. Xem migrations/archive/20260827_add_streak_milestones.sql. ---
create table public.streak_milestones (
  id uuid primary key default gen_random_uuid(),
  streak_days integer not null unique check (streak_days > 0),
  reward_token integer not null check (reward_token >= 0),
  -- Chưa có bảng badges trong schema hiện tại — cột giữ chỗ, KHÔNG có FK
  -- ở đây. Thêm FK bằng 1 migration riêng sau khi bảng badges tồn tại.
  badge_id uuid,
  created_at timestamptz not null default now()
);

alter table public.streak_milestones enable row level security;

create policy "authenticated users can view streak milestones"
  on public.streak_milestones for select
  to authenticated
  using (true);

create policy "admins manage streak milestones"
  on public.streak_milestones for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Chống nhận thưởng 1 mốc nhiều lần — current_quest_streak chỉ là 1 số
-- hiện tại (có thể tụt về 0 rồi lên lại), không tự nói mốc nào đã thưởng.
create table public.user_streak_milestone_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  streak_milestone_id uuid not null references public.streak_milestones (id),
  transaction_id uuid not null references public.transactions (id),
  claimed_at timestamptz not null default now(),
  unique (user_id, streak_milestone_id)
);

alter table public.user_streak_milestone_claims enable row level security;

create policy "users view their own streak milestone claims"
  on public.user_streak_milestone_claims for select
  using (auth.uid() = user_id);

create policy "admins view all streak milestone claims"
  on public.user_streak_milestone_claims for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Duy nhất đường ghi — kiểm streak hiện tại đã tới mốc chưa, kiểm chưa
-- claim mốc này lần nào, rồi gọi apply_transaction() giống mọi đường
-- thưởng khác — không có ledger riêng.
create function public.claim_streak_milestone(p_user_id uuid, p_streak_milestone_id uuid)
returns public.transactions as $$
declare
  v_milestone public.streak_milestones;
  v_current_streak integer;
  v_txn public.transactions;
begin
  select * into v_milestone from public.streak_milestones where id = p_streak_milestone_id;
  if v_milestone is null then
    raise exception 'Streak milestone not found';
  end if;

  select current_quest_streak into v_current_streak from public.profiles where id = p_user_id;
  if v_current_streak is null or v_current_streak < v_milestone.streak_days then
    raise exception 'User % has not reached streak_days %', p_user_id, v_milestone.streak_days;
  end if;

  if exists (
    select 1 from public.user_streak_milestone_claims
    where user_id = p_user_id and streak_milestone_id = p_streak_milestone_id
  ) then
    raise exception 'Streak milestone already claimed';
  end if;

  v_txn := public.apply_transaction(
    p_user_id, 'streak_bonus', v_milestone.reward_token,
    'streak_milestone', p_streak_milestone_id
  );

  insert into public.user_streak_milestone_claims (user_id, streak_milestone_id, transaction_id)
  values (p_user_id, p_streak_milestone_id, v_txn.id);

  return v_txn;
end;
$$ language plpgsql security definer;

-- p_user_id là tham số trần — chỉ service_role gọi được (xem lý do đầy
-- đủ ở 10l).
revoke execute on function public.claim_streak_milestone from public, anon, authenticated;
grant execute on function public.claim_streak_milestone to service_role;

-- --- 10k. streak_rescue — loại giao dịch TRỪ token khi user trả token
-- cứu streak (rescue_streak_with_tokens(), 10l) — tách khỏi 'streak_bonus'
-- (10i, khoản CỘNG) để báo cáo/đối soát đọc trực quan hơn, giống
-- purchase_chapter/purchase_credit. Xem
-- migrations/archive/20260827_add_streak_rescue_transaction_type.sql. ---
alter type public.transaction_type add value if not exists 'streak_rescue';

-- --- 10l. sync_reading_streak() + rescue_streak_with_tokens() — state
-- machine đầy đủ cho streak, chốt qua trao đổi trực tiếp:
--   - Kho thẻ nghỉ (streak_rest_days_banked, 10h): +1 thẻ mỗi 7 ngày
--     streak liên tục, TRẦN = min(31, 1 + floor(streak_days / 100)) —
--     trần tăng theo mốc streak (100 ngày -> trần 2, ..., 3000 ngày ->
--     trần tối đa 31). "31 ngày nghỉ" là TRẦN CỦA KHO, không phải
--     quota/tuần.
--   - Lỡ ĐÚNG 1 ngày: có thẻ -> tự trừ 1, streak KHÔNG tăng cho ngày đó
--     (giống streak freeze — "vô hình") nhưng KHÔNG reset. Hết thẻ ->
--     "at risk" (streak_at_risk_since), ĐÓNG BĂNG streak, chờ trả token
--     cứu trong 48h — hết hạn không cứu thì reset thật.
--   - Lỡ ≥ 2 ngày liên tiếp mà kho không đủ bù hết: KHÔNG có cứu (rescue
--     chỉ áp dụng lỡ đúng 1 ngày) — reset ngay, không ân hạn.
-- Xem migrations/archive/20260827_add_streak_sync_functions.sql. ---
create function public.sync_reading_streak(p_user_id uuid, p_activity_date date default current_date)
returns public.profiles as $$
declare
  v_profile public.profiles;
  v_gap integer;
  v_needed integer;
  v_cap integer;
begin
  select * into v_profile from public.profiles where id = p_user_id for update;
  if v_profile is null then
    raise exception 'User % not found', p_user_id;
  end if;

  if v_profile.streak_updated_at is null then
    update public.profiles set
      current_quest_streak = 1, streak_updated_at = p_activity_date,
      streak_rest_days_banked = 0, streak_at_risk_since = null
    where id = p_user_id
    returning * into v_profile;
    return v_profile;
  end if;

  -- Event trễ/trùng với ngày CŨ HƠN ngày đã ghi nhận — no-op, không lùi
  -- lại tính lại (tránh undo tiến trình do retry/lệch giờ client).
  if p_activity_date < v_profile.streak_updated_at then
    return v_profile;
  end if;

  v_gap := p_activity_date - v_profile.streak_updated_at;

  if v_gap = 0 then
    if v_profile.streak_at_risk_since is not null then
      update public.profiles set streak_at_risk_since = null where id = p_user_id returning * into v_profile;
    end if;
    return v_profile;
  end if;

  if v_gap = 1 then
    v_profile.current_quest_streak := v_profile.current_quest_streak + 1;
    v_cap := least(31, 1 + (v_profile.current_quest_streak / 100));
    if v_profile.current_quest_streak % 7 = 0 then
      v_profile.streak_rest_days_banked := least(v_cap, v_profile.streak_rest_days_banked + 1);
    end if;
    update public.profiles set
      current_quest_streak = v_profile.current_quest_streak, streak_updated_at = p_activity_date,
      streak_rest_days_banked = v_profile.streak_rest_days_banked, streak_at_risk_since = null
    where id = p_user_id
    returning * into v_profile;
    return v_profile;
  end if;

  v_needed := v_gap - 1;

  if v_profile.streak_rest_days_banked >= v_needed then
    update public.profiles set
      current_quest_streak = current_quest_streak + 1,
      streak_rest_days_banked = streak_rest_days_banked - v_needed,
      streak_updated_at = p_activity_date, streak_at_risk_since = null
    where id = p_user_id
    returning * into v_profile;
    return v_profile;
  end if;

  if v_needed = 1 then
    if v_profile.streak_at_risk_since is null then
      update public.profiles set streak_at_risk_since = now() where id = p_user_id returning * into v_profile;
    end if;
    return v_profile;
  end if;

  update public.profiles set
    current_quest_streak = 1, streak_updated_at = p_activity_date,
    streak_rest_days_banked = 0, streak_at_risk_since = null
  where id = p_user_id
  returning * into v_profile;
  return v_profile;
end;
$$ language plpgsql security definer;

revoke execute on function public.sync_reading_streak from public, anon, authenticated;
grant execute on function public.sync_reading_streak to service_role;

-- p_token_cost do caller (TS, src/lib/quests/config.ts) truyền vào —
-- KHÔNG hardcode số ở đây, giống create_withdrawal_request() nhận
-- p_amount_vnd đã tính sẵn từ tokensToVnd() thay vì tự tính lại trong SQL.
create function public.rescue_streak_with_tokens(p_user_id uuid, p_token_cost integer)
returns public.profiles as $$
declare
  v_profile public.profiles;
begin
  if p_token_cost <= 0 then
    raise exception 'p_token_cost must be positive, got %', p_token_cost;
  end if;

  select * into v_profile from public.profiles where id = p_user_id for update;
  if v_profile is null then
    raise exception 'User % not found', p_user_id;
  end if;

  if v_profile.streak_at_risk_since is null then
    raise exception 'Streak is not at risk — nothing to rescue';
  end if;

  if now() > v_profile.streak_at_risk_since + interval '48 hours' then
    update public.profiles set
      current_quest_streak = 0, streak_rest_days_banked = 0,
      streak_at_risk_since = null, streak_updated_at = null
    where id = p_user_id;
    raise exception 'Grace period expired — streak already reset';
  end if;

  perform public.apply_transaction(p_user_id, 'streak_rescue', -p_token_cost, 'streak_rescue', null);

  update public.profiles set
    streak_updated_at = current_date - 1, streak_at_risk_since = null
  where id = p_user_id
  returning * into v_profile;

  return v_profile;
end;
$$ language plpgsql security definer;

revoke execute on function public.rescue_streak_with_tokens from public, anon, authenticated;
grant execute on function public.rescue_streak_with_tokens to service_role;

-- "Không giới hạn số lần rescue" là quyết định chủ động (đã hỏi lại) —
-- hệ quả: current_quest_streak KHÔNG còn phản ánh hành vi đọc thật 100%
-- nếu user đủ token trả liên tục. Dùng streak cho chân dung độc giả thì
-- cân nhắc lọc riêng theo transactions.type = 'streak_rescue'.
--
-- 2 lỗ hổng phát hiện lúc soát schema cho Quest System (ngoài phạm vi
-- quest, đã VÁ và verify trên cả staging + production):
--   1. User tự PATCH token_balance/screenshot_penalty_*/... qua REST API
--      bằng anon key — vá ở phần 1 (revoke update on public.profiles) —
--      xem migrations/archive/20260827_restrict_profiles_column_grants.sql.
--   2. Các hàm reward cũ (apply_transaction, claim_daily_task,
--      create_withdrawal_request, grant_platform_bonus, settle_*,
--      increment_task_progress) không có REVOKE EXECUTE FROM PUBLIC
--      tường minh — Postgres mặc định cấp PUBLIC execute khi tạo hàm
--      mới, cho phép gọi thẳng RPC bằng anon key, tự chọn p_user_id là
--      người khác — vá ở đúng vị trí định nghĩa mỗi hàm (phần 6/6b/6c/
--      6d/6e/7 ở trên) — xem
--      migrations/archive/20260827_restrict_sensitive_rpc_execute_grants.sql.
--      Đi kèm: apply_transaction từng có 3 overload cùng tồn tại (mỗi
--      lần CREATE OR REPLACE đổi chữ ký lại tạo thêm bản mới, không ghi
--      đè được bản cũ) — dọn về đúng 1 bản, xem
--      migrations/archive/20260827_drop_stale_apply_transaction_overloads.sql.

-- ---------------------------------------------------------------------
-- 10m. user_quest_pool — random pool hàng ngày (mục 1.3), chốt qua trao
-- đổi trực tiếp (không có trong bản phác spec gốc). Khoảng trống thiết
-- kế: task_templates/user_daily_tasks (phần 7) là mô hình LAZY-PULL,
-- spec mục 1.3 cần mô hình PUSH (chốt sẵn N quest/ngày, cho reset đổi) —
-- cần bảng mới, KHÔNG dùng chung user_daily_tasks (vẫn giữ vai trò track
-- progress cũ). Xem migrations/archive/20260828_add_user_quest_pool.sql.
-- ---------------------------------------------------------------------
create table public.user_quest_pool (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  pool_date date not null default current_date,
  task_template_id uuid not null references public.task_templates (id),
  -- 0-based, ổn định qua reset — reset chỉ đổi task_template_id của
  -- đúng 1 dòng, không xáo lại vị trí các dòng khác trong ngày.
  slot_index integer not null check (slot_index >= 0),
  created_at timestamptz not null default now(),
  unique (user_id, pool_date, slot_index),
  unique (user_id, pool_date, task_template_id)
);

create index user_quest_pool_user_date_idx on public.user_quest_pool (user_id, pool_date);

alter table public.user_quest_pool enable row level security;

create policy "users view their own quest pool"
  on public.user_quest_pool for select
  using (auth.uid() = user_id);

create policy "admins view all quest pools"
  on public.user_quest_pool for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Chốt pool hôm nay — TS layer (QuestPoolService.generateTodayPool) tự
-- tính danh sách task_template_id (trọng số theo quest_type + cooldown +
-- ràng buộc tối thiểu discovery/engagement/khác), hàm này chỉ ghi ATOMIC.
-- pg_advisory_xact_lock chống race 2 lời gọi đồng thời cùng user+ngày.
create function public.create_quest_pool_for_today(
  p_user_id uuid,
  p_pool_date date,
  p_task_template_ids uuid[]
) returns setof public.user_quest_pool as $$
declare
  v_existing_count integer;
  v_id uuid;
  v_idx integer := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || p_pool_date::text, 0));

  select count(*) into v_existing_count
    from public.user_quest_pool
    where user_id = p_user_id and pool_date = p_pool_date;

  if v_existing_count > 0 then
    return query
      select * from public.user_quest_pool
      where user_id = p_user_id and pool_date = p_pool_date
      order by slot_index;
    return;
  end if;

  if p_task_template_ids is null or array_length(p_task_template_ids, 1) is null then
    raise exception 'p_task_template_ids must not be empty';
  end if;

  foreach v_id in array p_task_template_ids loop
    insert into public.user_quest_pool (user_id, pool_date, task_template_id, slot_index)
    values (p_user_id, p_pool_date, v_id, v_idx);

    insert into public.user_daily_tasks (user_id, template_id, task_date)
      values (p_user_id, v_id, p_pool_date)
      on conflict (user_id, template_id, task_date) do nothing;

    v_idx := v_idx + 1;
  end loop;

  return query
    select * from public.user_quest_pool
    where user_id = p_user_id and pool_date = p_pool_date
    order by slot_index;
end;
$$ language plpgsql security definer;

revoke execute on function public.create_quest_pool_for_today from public, anon, authenticated;
grant execute on function public.create_quest_pool_for_today to service_role;

-- Đổi 1 quest trong pool hôm nay — p_replacement_template_id do TS layer
-- chọn sẵn (CÙNG quest_type với quest bị thay ra — bắt buộc, không thì
-- reset có thể phá ràng buộc tối thiểu discovery/engagement/khác của
-- ngày đó). Ngân sách reset CHUNG 3 lần/ngày cho cả pool (không phải mỗi
-- quest riêng) — đếm trực tiếp quest_reset_events, không cột counter
-- riêng nào (tránh lệch nguồn sự thật).
-- Slice 3.1 (migrations/archive/20260927_add_contest_quests.sql): từ chối ô / mẫu sự kiện.
create function public.reset_quest_pool_slot(
  p_user_id uuid,
  p_pool_date date,
  p_task_template_id uuid,
  p_replacement_template_id uuid,
  p_max_resets_per_day integer
) returns public.user_quest_pool as $$
declare
  v_pool_row public.user_quest_pool;
  v_resets_today integer;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || p_pool_date::text, 0));

  select * into v_pool_row
    from public.user_quest_pool
    where user_id = p_user_id and pool_date = p_pool_date and task_template_id = p_task_template_id
    for update;
  if v_pool_row is null then
    raise exception 'Quest % not found in % pool for user %', p_task_template_id, p_pool_date, p_user_id;
  end if;

  -- Slice 3.1: ô sự kiện đổi qua reset_event_quest_slot(); nhiệm vụ thường chỉ đổi sang nhiệm vụ thường.
  if v_pool_row.slot_kind <> 'general' then
    raise exception 'Event quest slots are reset separately' using hint = 'event_slot';
  end if;
  if not exists (select 1 from public.task_templates where id = p_replacement_template_id and quest_pool = 'general') then
    raise exception 'Replacement must be a general quest' using hint = 'event_slot';
  end if;

  if p_task_template_id = p_replacement_template_id then
    raise exception 'Replacement quest must differ from the quest being reset';
  end if;

  if exists (
    select 1 from public.user_quest_pool
    where user_id = p_user_id and pool_date = p_pool_date and task_template_id = p_replacement_template_id
  ) then
    raise exception 'Replacement quest is already in today''s pool';
  end if;

  if exists (
    select 1 from public.user_daily_tasks
    where user_id = p_user_id and template_id = p_task_template_id and task_date = p_pool_date and completed
  ) then
    raise exception 'Cannot reset a quest already completed today';
  end if;

  select count(*) into v_resets_today
    from public.quest_reset_events
    where user_id = p_user_id and quest_source = 'task_template' and created_at::date = p_pool_date;
  if v_resets_today >= p_max_resets_per_day then
    raise exception 'Daily reset limit (%) reached', p_max_resets_per_day;
  end if;

  update public.user_quest_pool
    set task_template_id = p_replacement_template_id
    where id = v_pool_row.id
    returning * into v_pool_row;

  insert into public.user_daily_tasks (user_id, template_id, task_date)
    values (p_user_id, p_replacement_template_id, p_pool_date)
    on conflict (user_id, template_id, task_date) do nothing;

  insert into public.quest_reset_events (user_id, quest_id, quest_source, replaced_by_quest_id)
    values (p_user_id, p_task_template_id, 'task_template', p_replacement_template_id);

  update public.user_daily_tasks
    set reset_count = reset_count + 1
    where user_id = p_user_id and template_id = p_task_template_id and task_date = p_pool_date;

  return v_pool_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.reset_quest_pool_slot from public, anon, authenticated;
grant execute on function public.reset_quest_pool_slot to service_role;

-- ---------------------------------------------------------------------
-- 11. Hạ tầng Python — quest_generation_jobs (Phase 2, xem prompt triển
-- khai Quest System, mục "Hạ tầng Python server"). Postgres table làm
-- queue (poll định kỳ), KHÔNG dùng Redis/RabbitMQ — đúng khuyến nghị
-- "đơn giản, không cần thêm hạ tầng ở giai đoạn này". Chưa wire route
-- publish chương của Next.js tự insert job (quyết định chủ động, test
-- tay trước) — xem python-service/. Xem
-- migrations/archive/20260828_add_quest_generation_jobs.sql.
-- ---------------------------------------------------------------------
create table public.quest_generation_jobs (
  id uuid primary key default gen_random_uuid(),
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  status text not null default 'queued' check (status in ('queued', 'processing', 'done', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  error_message text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index quest_generation_jobs_poll_idx
  on public.quest_generation_jobs (created_at)
  where status = 'queued';

alter table public.quest_generation_jobs enable row level security;

create policy "admins view quest generation jobs"
  on public.quest_generation_jobs for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Không có policy insert/update cho "authenticated" — bảng hoàn toàn nội
-- bộ, chỉ Python worker (service role key RIÊNG, không dùng chung anon
-- key với frontend) và (sau này) route publish chương viết.


-- --- Gate nhiệm vụ ngày theo "for_role" (tác giả/người thu âm/thiết kế) —
-- NULL = áp dụng chung (mặc định đọc giả), cùng convention với quest_type
-- NULL. Unlock role tính bằng EXISTS trên books/audio_narrations/
-- design_items (src/lib/quests/creator-roles.ts), KHÔNG cache trên
-- profiles — hệ thống không xoá hàng thật nên EXISTS đã tự vĩnh viễn.
-- KHÔNG dùng profiles.creator_tags (tự khai, chưa có UI set, không mang
-- quyền hạn theo thiết kế gốc — xem phần 1). Xem
-- migrations/archive/20260908_add_task_template_role_gating.sql. ---
alter table public.task_templates add column for_role text;

alter table public.task_templates
  add constraint task_templates_for_role_check
  check (for_role is null or for_role in ('author', 'narrator', 'designer'));

-- --- Hệ thống Thành tựu (Achievements) — 1 khung chung cho mọi role, lọc +
-- tô màu theo for_role ở UI (NULL = chung/đọc giả, cùng convention
-- task_templates.for_role). Ghép nối với streak_milestones.badge_id
-- (placeholder từ migrations/archive/20260827_add_streak_milestones.sql) — mốc
-- streak dùng 1 hàng ở đây (metric NULL) chỉ để cấp metadata hiển thị,
-- unlock/claim streak vẫn qua claim_streak_milestone(), KHÔNG đổi. Chỉ 3
-- role sản phẩm dùng metric+threshold+sync_user_achievements(). Xem
-- migrations/archive/20260908_add_achievement_bonus_transaction_type.sql +
-- migrations/archive/20260908_add_achievements.sql. ---
alter type public.transaction_type add value if not exists 'achievement_bonus';

create table public.achievement_templates (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,
  for_role text,
  title text not null,
  description text,
  icon text,
  color_token text not null,
  metric text,
  threshold integer,
  reward_tokens integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint achievement_templates_for_role_check
    check (for_role is null or for_role in ('author', 'narrator', 'designer')),
  constraint achievement_templates_metric_check
    check (metric is null or metric in (
      'books_published', 'audio_published', 'design_published',
      'chapters_read', 'genres_read_count', 'night_reads_count',
      'finished_stories_count', 'longest_consecutive_chapters',
      'distinct_reading_days_count', 'max_reading_sessions_per_day',
      'max_gap_days_same_book', 'weekend_both_days_read',
      'max_books_read_same_genre', 'max_genres_within_15_days', 'topup_count',
      'sad_ending_finished_count', 'underrated_finished_count',
      'bookmarked_books_count', 'max_bookmarked_books_same_genre',
      'saved_highlights_count',
      'villain_followed_count', 'hero_followed_count', 'character_guardian_achieved'
    )),
  constraint achievement_templates_metric_threshold_check
    check ((metric is null) = (threshold is null)),
  constraint achievement_templates_threshold_check check (threshold is null or threshold > 0),
  constraint achievement_templates_reward_tokens_check check (reward_tokens >= 0)
);

alter table public.achievement_templates enable row level security;

create policy "authenticated users can view active achievement templates"
  on public.achievement_templates for select
  to authenticated
  using (active);

create policy "admins manage achievement templates"
  on public.achievement_templates for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create table public.user_achievements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  achievement_id uuid not null references public.achievement_templates (id) on delete cascade,
  transaction_id uuid references public.transactions (id),
  unlocked_at timestamptz not null default now(),
  unique (user_id, achievement_id)
);

alter table public.user_achievements enable row level security;

create policy "users view their own achievements"
  on public.user_achievements for select
  using (auth.uid() = user_id);

create policy "admins view all user achievements"
  on public.user_achievements for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index user_achievements_user_idx on public.user_achievements (user_id);

alter table public.streak_milestones
  add constraint streak_milestones_badge_id_fkey
  foreign key (badge_id) references public.achievement_templates (id);

create function public.sync_user_achievements(p_user_id uuid)
returns setof public.user_achievements as $$
declare
  v_template public.achievement_templates;
  v_count integer;
  v_txn public.transactions;
  v_row public.user_achievements;
begin
  for v_template in
    select * from public.achievement_templates
    where active and metric is not null
      and id not in (
        select achievement_id from public.user_achievements where user_id = p_user_id
      )
  loop
    v_count := case v_template.metric
      when 'books_published' then
        (select count(*) from public.books where author_id = p_user_id and published)
      when 'audio_published' then
        (select count(*) from public.audio_narrations where narrator_id = p_user_id)
      when 'design_published' then
        (select count(*) from public.design_items where illustrator_id = p_user_id)
      when 'chapters_read' then
        (select count(distinct chapter_id) from public.reading_history
           where user_id = p_user_id and chapter_id is not null)
      when 'genres_read_count' then
        (select count(distinct b.genre) from public.reading_history rh
           join public.books b on b.id = rh.book_id
           where rh.user_id = p_user_id and b.genre is not null)
      when 'night_reads_count' then
        -- Giờ server/UTC thống nhất, không theo timezone từng user — cùng
        -- quyết định đã có cho ranh giới "1 ngày" của quest pool.
        (select count(*) from public.reading_history
           where user_id = p_user_id
             and (extract(hour from timezone('utc', read_at)) >= 22
                  or extract(hour from timezone('utc', read_at)) < 2))
      when 'finished_stories_count' then
        (select count(distinct rh.book_id) from public.reading_history rh
           join public.chapters c on c.id = rh.chapter_id
           where rh.user_id = p_user_id and c.is_last_chapter = true)
      when 'longest_consecutive_chapters' then
        (with read_chapters as (
           select distinct c.book_id, c.order_index
           from public.reading_history rh
           join public.chapters c on c.id = rh.chapter_id
           where rh.user_id = p_user_id
         ), grp as (
           select book_id, order_index - row_number() over (partition by book_id order by order_index) as g
           from read_chapters
         )
         select coalesce(max(run_length), 0) from (
           select book_id, g, count(*) as run_length from grp group by book_id, g
         ) runs)
      when 'distinct_reading_days_count' then
        (select count(distinct read_at::date) from public.reading_history where user_id = p_user_id)
      when 'max_reading_sessions_per_day' then
        (with events as (
           select read_at::date as d, read_at,
                  read_at - lag(read_at) over (partition by read_at::date order by read_at) as gap
           from public.reading_history where user_id = p_user_id
         )
         select coalesce(max(session_count), 0) from (
           select d, count(*) filter (where gap is null or gap > interval '30 minutes') as session_count
           from events group by d
         ) s)
      when 'max_gap_days_same_book' then
        (with book_events as (
           select book_id, read_at - lag(read_at) over (partition by book_id order by read_at) as gap
           from public.reading_history where user_id = p_user_id
         )
         select coalesce(max(extract(day from gap)::integer), 0) from book_events)
      when 'weekend_both_days_read' then
        (select case when
           exists(select 1 from public.reading_history where user_id = p_user_id and extract(dow from read_at) = 6)
           and exists(select 1 from public.reading_history where user_id = p_user_id and extract(dow from read_at) = 0)
         then 1 else 0 end)
      when 'max_books_read_same_genre' then
        (select coalesce(max(cnt), 0) from (
           select b.genre, count(distinct rh.book_id) as cnt
           from public.reading_history rh join public.books b on b.id = rh.book_id
           where rh.user_id = p_user_id and b.genre is not null
           group by b.genre
         ) t)
      when 'max_genres_within_15_days' then
        (with first_genre_read as (
           select b.genre, min(rh.read_at) as first_read
           from public.reading_history rh join public.books b on b.id = rh.book_id
           where rh.user_id = p_user_id and b.genre is not null
           group by b.genre
         )
         select coalesce(max(cnt), 0) from (
           select o1.genre, count(*) as cnt
           from first_genre_read o1
           join first_genre_read o2 on o2.first_read between o1.first_read and o1.first_read + interval '15 days'
           group by o1.genre
         ) t)
      when 'topup_count' then
        (select count(*) from public.transactions
           where user_id = p_user_id and type = 'topup' and status <> 'reversed')
      when 'sad_ending_finished_count' then
        (select count(distinct rh.book_id) from public.reading_history rh
           join public.chapters c on c.id = rh.chapter_id
           join public.books b on b.id = rh.book_id
           where rh.user_id = p_user_id and c.is_last_chapter = true
             and exists (select 1 from unnest(b.tags) tg where lower(trim(tg)) = 'kết buồn'))
      when 'underrated_finished_count' then
        (select count(distinct rh.book_id) from public.reading_history rh
           join public.chapters c on c.id = rh.chapter_id
           join public.books b on b.id = rh.book_id
           where rh.user_id = p_user_id and c.is_last_chapter = true and b.view_count < 50)
      when 'bookmarked_books_count' then
        (select count(distinct rli.book_id) from public.reading_list_items rli
           join public.reading_lists rl on rl.id = rli.list_id
           where rl.user_id = p_user_id)
      when 'max_bookmarked_books_same_genre' then
        (select coalesce(max(cnt), 0) from (
           select b.genre, count(distinct rli.book_id) as cnt
           from public.reading_list_items rli
           join public.reading_lists rl on rl.id = rli.list_id
           join public.books b on b.id = rli.book_id
           where rl.user_id = p_user_id and b.genre is not null
           group by b.genre
         ) t)
      when 'saved_highlights_count' then
        (select count(*) from public.highlights where user_id = p_user_id)
      when 'villain_followed_count' then
        (select count(*) from public.character_follows cf
           join public.characters ch on ch.id = cf.character_id
           where cf.follower_id = p_user_id and ch.role = 'villain')
      when 'hero_followed_count' then
        (select count(*) from public.character_follows cf
           join public.characters ch on ch.id = cf.character_id
           where cf.follower_id = p_user_id and ch.role = 'hero')
      when 'character_guardian_achieved' then
        (select case when exists (
           select 1 from public.character_follows cf
           where cf.follower_id = p_user_id
             and not exists (
               select 1 from public.chapter_characters cc
               join public.chapters c on c.id = cc.chapter_id
               where cc.character_id = cf.character_id and c.published
                 and not exists (
                   select 1 from public.reading_history rh
                   where rh.user_id = p_user_id and rh.chapter_id = c.id
                 )
             )
             and exists (
               select 1 from public.chapter_characters cc
               join public.chapters c on c.id = cc.chapter_id
               where cc.character_id = cf.character_id and c.published
             )
         ) then 1 else 0 end)
      else 0
    end;

    if v_count >= v_template.threshold then
      v_txn := null;
      if v_template.reward_tokens > 0 then
        v_txn := public.apply_transaction(
          p_user_id, 'achievement_bonus', v_template.reward_tokens,
          'achievement', v_template.id
        );
      end if;

      insert into public.user_achievements (user_id, achievement_id, transaction_id)
      values (p_user_id, v_template.id, v_txn.id)
      returning * into v_row;

      return next v_row;
    end if;
  end loop;

  return;
end;
$$ language plpgsql security definer;

revoke execute on function public.sync_user_achievements from public, anon, authenticated;
grant execute on function public.sync_user_achievements to service_role;

-- Daily writing goal (author words per day): 20261009_author_daily_words.sql

create table if not exists public.author_writing_goals (
  user_id uuid primary key references auth.users (id) on delete cascade,
  daily_words integer not null check (daily_words between 50 and 50000),
  updated_at timestamptz not null default now()
);

create table if not exists public.author_daily_words (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null default current_date,
  words integer not null default 0 check (words >= 0),
  primary key (user_id, day)
);

create table if not exists public.chapter_word_marks (
  chapter_id uuid primary key references public.chapters (id) on delete cascade,
  max_words integer not null check (max_words >= 0)
);

alter table public.author_writing_goals enable row level security;
alter table public.author_daily_words enable row level security;
alter table public.chapter_word_marks enable row level security;

drop policy if exists "users manage their own writing goal" on public.author_writing_goals;
create policy "users manage their own writing goal" on public.author_writing_goals for all
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "users read their own daily words" on public.author_daily_words;
create policy "users read their own daily words" on public.author_daily_words for select
  using (user_id = auth.uid());
-- chapter_word_marks: no policy — only the trigger (security definer) touches it.

revoke all on public.author_writing_goals, public.author_daily_words, public.chapter_word_marks from anon;
revoke all on public.chapter_word_marks from authenticated;
revoke insert, update, delete, truncate, references, trigger on public.author_daily_words from public, authenticated;
revoke truncate, references, trigger on public.author_writing_goals from public, authenticated;
grant select on public.author_daily_words to authenticated;
grant select, insert, update, delete on public.author_writing_goals to authenticated;
grant all on public.author_writing_goals, public.author_daily_words, public.chapter_word_marks to service_role;

-- Same rule as countWords() in src/lib/authoring/split-chapters.ts (/\S+/g),
-- incl. Unicode spaces (see contest_word_count in 11_contests.sql).
create or replace function public.chapter_word_count(p text)
returns integer language sql immutable parallel safe as $$
  select count(*)::integer
  from regexp_matches(
    regexp_replace(coalesce(p, ''), '[   -     　﻿]', ' ', 'g'),
    '\S+', 'g'
  );
$$;

create or replace function public.record_chapter_words() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_author uuid;
  v_new integer;
  v_mark integer;
begin
  if new.content is not distinct from old.content then return new; end if;
  select author_id into v_author from public.books where id = new.book_id;
  if v_author is null then return new; end if;
  v_new := public.chapter_word_count(new.content);

  -- First edit since this feature shipped: the chapter's old length is the baseline.
  insert into public.chapter_word_marks (chapter_id, max_words)
    values (new.id, public.chapter_word_count(old.content))
    on conflict (chapter_id) do nothing;
  select max_words into v_mark from public.chapter_word_marks where chapter_id = new.id for update;

  if v_new > v_mark then
    update public.chapter_word_marks set max_words = v_new where chapter_id = new.id;
    insert into public.author_daily_words (user_id, day, words) values (v_author, current_date, v_new - v_mark)
      on conflict (user_id, day) do update set words = public.author_daily_words.words + excluded.words;
  end if;
  return new;
end $$;
revoke all on function public.record_chapter_words() from public, anon, authenticated;

drop trigger if exists chapter_record_words on public.chapters;
create trigger chapter_record_words after update of content on public.chapters
for each row execute function public.record_chapter_words();


-- Chapter version history: 20261009_chapter_versions.sql

create table if not exists public.chapter_versions (
  id uuid primary key default gen_random_uuid(),
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  title text not null,
  content text not null,
  word_count integer not null,
  content_version integer not null,
  created_at timestamptz not null default now()
);
create index if not exists chapter_versions_chapter_created_idx on public.chapter_versions (chapter_id, created_at desc);

alter table public.chapter_versions enable row level security;
revoke all on public.chapter_versions from public, anon, authenticated;
grant all on public.chapter_versions to service_role;

create or replace function public.snapshot_chapter_version() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_last timestamptz;
  v_old integer := char_length(coalesce(old.content, ''));
  v_new integer := char_length(coalesce(new.content, ''));
begin
  if new.content_purged_at is not null and old.content_purged_at is null then
    delete from public.chapter_versions where chapter_id = new.id;
    return new;
  end if;
  if new.content is not distinct from old.content or new.removed_at is not null or btrim(coalesce(old.content, '')) = '' then
    return new;
  end if;
  select max(created_at) into v_last from public.chapter_versions where chapter_id = new.id;
  if v_last is null or v_last < now() - interval '10 minutes' or abs(v_new - v_old) > greatest(200, v_old / 5) then
    insert into public.chapter_versions (chapter_id, title, content, word_count, content_version)
      values (old.id, old.title, old.content, public.chapter_word_count(old.content), old.content_version);
    delete from public.chapter_versions where chapter_id = new.id and id not in (
      select id from public.chapter_versions where chapter_id = new.id order by created_at desc limit 50);
  end if;
  return new;
end $$;
revoke all on function public.snapshot_chapter_version() from public, anon, authenticated;

drop trigger if exists chapter_snapshot_version on public.chapters;
create trigger chapter_snapshot_version after update of content on public.chapters
for each row execute function public.snapshot_chapter_version();

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/06_social_and_messaging.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 06 — Mạng xã hội & tin nhắn  (06_social_and_messaging.sql)
-- =======================================================================
-- Phạm vi: Theo dõi tác giả, tin nhắn 1-1 (direct_messages + ngữ cảnh),
-- thông báo, realtime publication.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     author_follows, direct_messages, notifications
--
-- Gộp từ migration (migrations/archive/):
--   20260824_add_author_follows.sql, 20260828_add_direct_messages.sql,
--   20260908_add_chapter_moderation_and_notifications.sql,
--   20260908_add_direct_message_context.sql,
--   20260912_add_direct_messages_participant_indexes.sql,
--   20260914_add_notifications_user_created_idx.sql,
--   20260924_enable_realtime_messages_notifications.sql
--
-- Phụ thuộc (phải chạy trước): không có
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- --- Theo dõi tác giả, dạng toggle (nút Theo dõi/Đang theo dõi ở trang
-- đọc chương) — quan hệ profile-to-profile nên đặt ngay đây, không thuộc
-- phần 3 (books/chapters). Composite PK, giống book_progress, không có
-- bảng nào khác cần FK trỏ vào 1 dòng follow. Route API thật dùng
-- service-role + userId resolve qua getAuthedUserId() (src/lib/wallet/session.ts)
-- — RLS dưới đây chỉ là defense-in-depth. Xem
-- migrations/archive/20260824_add_author_follows.sql. ---
create table public.author_follows (
  follower_id uuid not null references auth.users (id) on delete cascade,
  author_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, author_id),
  constraint author_follows_no_self_follow check (follower_id <> author_id)
);

create index author_follows_author_id_idx on public.author_follows (author_id);

alter table public.author_follows enable row level security;

create policy "followers manage their own follow rows"
  on public.author_follows for all
  using (auth.uid() = follower_id)
  with check (auth.uid() = follower_id and follower_id <> author_id);

-- --- Nhắn tin 1-1 (tab "Hội thoại" ở /ca-nhan, nút "Nhắn tin" ở
-- /ket-noi) — 1 bảng duy nhất, không tách conversations/participants
-- riêng vì đây chỉ là chat 1-1 (không có group chat), "cuộc hội thoại"
-- giữa 2 người suy ra trực tiếp từ cặp (sender_id, recipient_id). Route
-- thật dùng service-role (khớp pattern api/profile/cover, .../identity)
-- — RLS dưới đây chỉ là defense-in-depth. Xem
-- migrations/archive/20260828_add_direct_messages.sql. ---
create table public.direct_messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users (id) on delete cascade,
  recipient_id uuid not null references auth.users (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),
  -- null = người nhận chưa đọc. Chỉ có đọc/chưa đọc, không có trạng thái
  -- "đã gửi/đã nhận" như app chat thật.
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint direct_messages_no_self_message check (sender_id <> recipient_id)
);

-- Lọc theo least/greatest(sender_id, recipient_id) để 1 index dùng được
-- cho truy vấn "toàn bộ tin giữa tôi và người X" ở cả 2 chiều gửi/nhận.
create index direct_messages_thread_idx
  on public.direct_messages (least(sender_id, recipient_id), greatest(sender_id, recipient_id), created_at);

create index direct_messages_unread_idx
  on public.direct_messages (recipient_id, sender_id) where read_at is null;

-- Phục vụ GET /api/messages (danh sách hội thoại — "sender_id = :me OR
-- recipient_id = :me", không lọc theo 1 đối tác cụ thể nên
-- direct_messages_thread_idx ở trên không dùng được). Xem
-- migrations/archive/20260912_add_direct_messages_participant_indexes.sql —
-- migration đó dùng CREATE INDEX CONCURRENTLY (production đã có
-- traffic), ở đây dùng cú pháp thường vì schema.sql chỉ dùng để dựng
-- project mới từ đầu (chưa có traffic, không cần CONCURRENTLY).
create index direct_messages_sender_created_idx
  on public.direct_messages (sender_id, created_at desc);

create index direct_messages_recipient_created_idx
  on public.direct_messages (recipient_id, created_at desc);

alter table public.direct_messages enable row level security;

create policy "participants read their own messages"
  on public.direct_messages for select
  using (auth.uid() = sender_id or auth.uid() = recipient_id);

create policy "users send messages as themselves"
  on public.direct_messages for insert
  with check (auth.uid() = sender_id);

create policy "recipients mark messages read"
  on public.direct_messages for update
  using (auth.uid() = recipient_id)
  with check (auth.uid() = recipient_id);

-- "Mục Thông báo" — lớp (A) ngắn gọn (title + link). Nội dung đầy đủ (lớp
-- B) nằm ở direct_messages, không lặp lại ở đây. `type` không CHECK cứng
-- để thêm loại thông báo mới sau này không cần sửa migration.
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  type text not null,
  title text not null,
  link text,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.notifications enable row level security;

create policy "users view their own notifications"
  on public.notifications for select
  using (auth.uid() = user_id);

create policy "users mark their own notifications read"
  on public.notifications for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create index notifications_user_unread_idx
  on public.notifications (user_id, created_at) where read_at is null;

-- Phục vụ GET /api/notifications (mọi thông báo, không chỉ chưa đọc) — xem
-- migrations/archive/20260914_add_notifications_user_created_idx.sql.
create index notifications_user_created_idx
  on public.notifications (user_id, created_at desc);

-- Realtime cho tin nhắn + thông báo (app mobile đăng ký postgres_changes; RLS
-- SELECT ở trên quyết định ai nhận hàng nào) — xem
-- migrations/archive/20260924_enable_realtime_messages_notifications.sql. Đặt sau khi cả
-- direct_messages và notifications đã được tạo.
do $$
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    return;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'direct_messages') then
    alter publication supabase_realtime add table public.direct_messages;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;

-- --- Tách "hòm thư" trong Hội thoại theo NGỮ CẢNH tin nhắn (context) —
-- cho phép 1 admin vừa gửi tin gỡ chương (kiểm duyệt) vừa tự chat bình
-- thường với CÙNG 1 tác giả mà không bị trộn vào chung 1 hòm thư. Danh
-- tính người gửi LUÔN hiển thị thật (context không dùng để che giấu) —
-- xem migrations/archive/20260908_add_direct_message_context.sql. ---
alter table public.direct_messages
  add column context text not null default 'personal' check (context in ('personal', 'moderation'));

drop index if exists direct_messages_thread_idx;
create index direct_messages_thread_idx
  on public.direct_messages (
    least(sender_id, recipient_id),
    greatest(sender_id, recipient_id),
    context,
    created_at
  );

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/07_design.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 07 — Thiết kế (ảnh)  (07_design.sql)
-- =======================================================================
-- Phạm vi: design_items + view công khai, lượt thích, album, bình luận, ảnh
-- bìa sách (books.cover_design_item_id + link_cover_to_book), bucket
-- design-images.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     design_items, design_item_likes, design_albums, design_comments,
--     design_comment_likes
--   View:
--     design_item_like_counts, public_design_items,
--     design_comment_like_counts
--   Hàm:
--     increment_design_item_share_count, prevent_direct_cover_change,
--     link_cover_to_book, regenerate_design_share_token
--   Kiểu (enum):
--     content_source
--   Storage bucket:
--     design-images
--   Thêm cột vào bảng của file trước:
--     books.cover_design_item_id
--
-- Gộp từ migration (migrations/archive/):
--   20260901_add_design_item_gallery_metadata.sql,
--   20260917_add_design_audio_comments.sql,
--   20260919_add_design_albums_and_multi_upload.sql,
--   20260921_add_design_item_publish_state.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 9. Audio & Thiết kế — kho độc lập, liên kết vào truyện qua SHARE LINK
-- ---------------------------------------------------------------------
-- Mô hình (bản sửa — thêm cơ chế share-token, giống Google Drive):
--
--   • Diễn viên lồng tiếng / họa sĩ upload TỰ DO vào kho Audio / Thiết kế
--     — độc lập, không cần thuộc về chương/truyện nào cả lúc tạo.
--   • Kho này CÓ trang duyệt công khai (ai cũng xem/nghe được, giống
--     browse file "chỉ xem" trên Drive) — nhưng xem công khai KHÔNG đồng
--     nghĩa với việc ai cũng link được vào truyện của họ.
--   • Muốn link, tác giả cần đúng "share link" — một chuỗi bí mật
--     (`share_token`) do chủ sở hữu tạo ra và tự tay gửi cho tác giả sau
--     khi thoả thuận ngoài nền tảng. `share_token` KHÔNG xuất hiện ở
--     trang duyệt công khai — chỉ chủ sở hữu xem được token của chính
--     mình để copy đi chia sẻ, y hệt nút "Get link" của Google Drive.
--   • Copy id/URL từ vị trí người nghe/xem (trang duyệt công khai) sẽ
--     KHÔNG link được — vì hàm liên kết bắt buộc kiểm tra token đúng,
--     không chỉ id đúng.
--   • Tác giả tự upload từ máy (không qua ai khác): app tạo hộ 1 dòng
--     audio_narrations/design_items với narrator_id/illustrator_id =
--     chính tác giả, lấy luôn token vừa tạo (họ đang sở hữu, không cần ai
--     cho phép) để tự link cho mình trong cùng 1 thao tác.


create type public.content_source as enum ('independent', 'story_upload');

-- --- Kho Thiết kế (ảnh bìa, minh hoạ) ---
create table public.design_items (
  id uuid primary key default gen_random_uuid(),
  illustrator_id uuid not null references auth.users (id) on delete cascade,
  title text not null,
  image_url text not null, -- path trong bucket 'design-images'
  -- Nullable: ảnh bìa tạo tự động qua luồng story_upload không hỏi họa sĩ
  -- điền gì — chỉ nội dung đăng độc lập ở /thiet-ke/new mới bắt buộc chọn.
  -- Xem migrations/archive/20260901_add_design_item_gallery_metadata.sql.
  category text,
  description text,
  share_count integer not null default 0,
  source public.content_source not null default 'independent',
  -- Chuỗi bí mật để chia sẻ quyền link — 48 ký tự hex (192 bit), không
  -- đoán được. Đừng lộ cột này ra bất kỳ view/API công khai nào.
  share_token text not null default encode(extensions.gen_random_bytes(24), 'hex'),
  created_at timestamptz not null default now(),
  constraint design_items_share_count_check check (share_count >= 0),
  constraint design_items_category_check
    check (category is null or category in ('bia_truyen', 'minh_hoa', 'fan_art', 'poster_audio'))
);

alter table public.design_items enable row level security;

-- CHỈ chủ sở hữu xem được toàn bộ dòng (bao gồm share_token, để họ copy
-- đi chia sẻ) — KHÔNG có policy "public select" trên bảng gốc này.
create policy "illustrators view their own design items (incl. share token)"
  on public.design_items for select
  using (auth.uid() = illustrator_id);

create policy "illustrators insert their own design items"
  on public.design_items for insert
  with check (auth.uid() = illustrator_id);

create policy "illustrators update their own design items"
  on public.design_items for update
  using (auth.uid() = illustrator_id);

create policy "illustrators delete their own design items"
  on public.design_items for delete
  using (auth.uid() = illustrator_id);

-- View công khai public_design_items: đã chuyển xuống ngay sau khi
-- design_items có đủ album_id/alt_text/deleted_at/published_at (bên dưới).

-- Bảng riêng cho lượt thích (toggle, 1 dòng/(tác phẩm, người thích)) —
-- cùng pattern "aggregate qua view riêng, bảng gốc owner-only RLS" như
-- chapter_votes/chapter_vote_counts. Xem
-- migrations/archive/20260901_add_design_item_gallery_metadata.sql.
create table public.design_item_likes (
  design_item_id uuid not null references public.design_items (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (design_item_id, user_id)
);

create index design_item_likes_design_item_id_idx on public.design_item_likes (design_item_id);

alter table public.design_item_likes enable row level security;

create policy "users manage their own design item likes"
  on public.design_item_likes for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create view public.design_item_like_counts as
  select design_item_id, count(*)::integer as like_count
  from public.design_item_likes
  group by design_item_id;

-- --- Albums ("board") — long-lived grouping of design_items, shared name
-- + art_style across every item in it (xem
-- migrations/archive/20260919_add_design_albums_and_multi_upload.sql). Hiện ở cả
-- form đăng /thiet-ke/new VÀ trang duyệt công khai /thiet-ke (khác nhãn
-- nội bộ chỉ dùng lúc đăng) — không có cột bí mật nào nên select công khai
-- thẳng trên bảng gốc, không cần view public_* riêng như design_items. ---
create table public.design_albums (
  id uuid primary key default gen_random_uuid(),
  illustrator_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  description text,
  -- 10 giá trị lấy từ cột "Phong cách nghệ thuật" của mega-menu
  -- (nav-strip-links.tsx) — xem src/lib/design/art-styles.ts.
  art_style text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint design_albums_art_style_check
    check (art_style in (
      'anime_manga', 'ban_ta_thuc', 'ta_thuc', 'chibi', 'flat_vector',
      'co_trang', 'dark_fantasy', 'pixel_art', 'painterly', 'render_3d'
    ))
);

create index design_albums_illustrator_id_idx on public.design_albums (illustrator_id);

alter table public.design_albums enable row level security;

create policy "anyone can view design albums"
  on public.design_albums for select
  using (true);

create policy "illustrators insert their own design albums"
  on public.design_albums for insert
  with check (auth.uid() = illustrator_id);

create policy "illustrators update their own design albums"
  on public.design_albums for update
  using (auth.uid() = illustrator_id);

create policy "illustrators delete their own design albums"
  on public.design_albums for delete
  using (auth.uid() = illustrator_id);

-- --- design_items: album_id/alt_text/deleted_at (mở rộng theo cùng
-- migration ở trên) — category_check mở rộng 4 → 14 giá trị, CỘNG THÊM
-- không remap: 'bia_truyen'/'fan_art' giữ nguyên slug (chỉ đổi nhãn hiện ở
-- UI thành "Bìa truyện/sách"/"Fanart"), 'minh_hoa'/'poster_audio' giữ
-- nguyên không đổi, 10 slug mới cho các mục mega-menu chưa có tương đương.
-- Xem src/lib/design/get-design-gallery.ts (DESIGN_CATEGORIES). ---
alter table public.design_items
  add column album_id uuid references public.design_albums (id) on delete set null,
  add column alt_text text,
  add column deleted_at timestamptz;

create index design_items_album_id_idx on public.design_items (album_id) where album_id is not null;

alter table public.design_items drop constraint design_items_category_check;
alter table public.design_items
  add constraint design_items_category_check
  check (category is null or category in (
    'bia_truyen', 'nhan_vat_don', 'nhan_vat_nhom', 'vu_khi_trang_bi',
    'boi_canh_phong_canh', 'linh_vat', 'trang_phuc', 'chibi_deform',
    'emote_pack', 'logo_icon', 'fan_art', 'tranh_doi', 'minh_hoa', 'poster_audio'
  ));

-- Cột-cấp GRANT — policy "illustrators update their own design items" ở
-- trên chỉ chặn theo HÀNG, không theo CỘT, nên nếu không có REVOKE/GRANT
-- này, client tự PATCH thẳng share_token/image_url qua Supabase REST API
-- được, bỏ qua regenerate_design_share_token() và route upload. Cùng
-- pattern books (20260825_restrict_books_column_grants.sql).
revoke update on public.design_items from authenticated;
grant update (title, description, category, alt_text, album_id, deleted_at) on public.design_items to authenticated;

-- --- design_items: published_at (xem
-- migrations/archive/20260921_add_design_item_publish_state.sql) — null = draft
-- riêng của họa sĩ (chưa hiện qua public_design_items bên dưới), có giá trị
-- = đã công khai. POST /api/design (đăng ảnh) không set cột này, mặc
-- định NULL; POST /api/design/publish (bấm "Hoàn tất") set = now().
-- Ngoại lệ: ảnh bìa tác giả tự tải lên (POST
-- /api/authoring/books/[bookId]/cover) set published_at ngay lúc tạo — xem
-- migrations/20260929_publish_book_cover_design_items.sql. ---
alter table public.design_items
  add column published_at timestamptz;

grant update (published_at) on public.design_items to authenticated;

-- View công khai cho trang "duyệt kho Thiết kế" — CỐ Ý không có
-- share_token. Đây là view app dùng để hiện danh sách công khai. Lọc
-- deleted_at is null ngay ở đây (xem
-- migrations/archive/20260919_add_design_albums_and_multi_upload.sql) — MỌI nơi
-- đọc công khai (gallery/search/comments/likes) đi qua view này, không
-- đọc bảng gốc, nên chỉ cần lọc 1 chỗ. Đặt sau các ALTER ở trên vì view
-- đọc album_id/alt_text/deleted_at/published_at.
create view public.public_design_items as
  select id, illustrator_id, title, image_url, source, created_at, category, description, share_count,
         album_id, alt_text, published_at
  from public.design_items
  where deleted_at is null and published_at is not null;

-- security definer: tăng share_count an toàn dưới race condition, không
-- cho client tự set bằng bất kỳ số nào — chỉ +1 đúng 1 tác phẩm/lần gọi.
-- Không yêu cầu đăng nhập, giống increment_book_view_count.
create function public.increment_design_item_share_count(p_design_item_id uuid)
returns void as $$
  update public.design_items set share_count = share_count + 1 where id = p_design_item_id;
$$ language sql security definer set search_path = public;

grant execute on function public.increment_design_item_share_count(uuid) to anon, authenticated;

-- --- Bình luận cho 1 tác phẩm thiết kế — mirror anchored_comments nhưng bỏ
-- paragraph_index/char_start/char_end/quest_id (không có khái niệm "đoạn
-- văn" hay "quest neo comment" ở đây). Reply 1 cấp duy nhất, enforce ở API
-- route, không phải CHECK DB. Xem migrations/archive/20260917_add_design_audio_comments.sql. ---
create table public.design_comments (
  id uuid primary key default gen_random_uuid(),
  design_item_id uuid not null references public.design_items (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  content text not null check (char_length(trim(content)) > 0),
  parent_comment_id uuid references public.design_comments (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index design_comments_design_item_id_idx on public.design_comments (design_item_id);
create index design_comments_parent_idx on public.design_comments (parent_comment_id) where parent_comment_id is not null;

alter table public.design_comments enable row level security;

create policy "design comments are publicly readable"
  on public.design_comments for select
  using (true);

create policy "users write their own design comments"
  on public.design_comments for insert
  with check (auth.uid() = user_id);

create policy "users delete their own design comments"
  on public.design_comments for delete
  using (auth.uid() = user_id);

create policy "admins moderate design comments"
  on public.design_comments for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Toggle thích 1 bình luận — cùng pattern design_item_likes (aggregate qua
-- view riêng, bảng gốc owner-only RLS).
create table public.design_comment_likes (
  comment_id uuid not null references public.design_comments (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);

create index design_comment_likes_comment_id_idx on public.design_comment_likes (comment_id);

alter table public.design_comment_likes enable row level security;

create policy "users manage their own design comment likes"
  on public.design_comment_likes for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create view public.design_comment_like_counts as
  select comment_id, count(*)::integer as like_count
  from public.design_comment_likes
  group by comment_id;

-- --- Ảnh bìa sách — cùng cơ chế token, nhưng gắn thẳng vào cột
-- books.cover_design_item_id thay vì 1 bảng liên kết riêng (1 sách chỉ
-- có 1 bìa tại 1 thời điểm, khác audio có thể nhiều bản cùng lúc). ---
alter table public.books
  add column cover_design_item_id uuid references public.design_items (id) on delete set null;

-- Chặn việc UPDATE trực tiếp cột này qua policy "authors update their own
-- books" ở phần 3 (policy đó cho sửa TOÀN BỘ cột, không phân biệt được
-- "sửa title" với "sửa cover" — RLS không làm được điều này). Trigger này
-- chặn khi giá trị mới KHÁC NULL và bị đổi trực tiếp — cho phép xoá bìa
-- (set về null) thoải mái vì việc đó không cần ai cho phép, chỉ chặn việc
-- ĐẶT bìa mới ngoài hàm link_cover_to_book().
create function public.prevent_direct_cover_change()
returns trigger as $$
begin
  if new.cover_design_item_id is distinct from old.cover_design_item_id
     and new.cover_design_item_id is not null
     and coalesce(current_setting('vinh.allow_cover_change', true), 'false') <> 'true' then
    raise exception 'Dùng link_cover_to_book() để đổi bìa — không update trực tiếp được';
  end if;
  return new;
end;
$$ language plpgsql;

create trigger enforce_cover_via_function
  before update on public.books
  for each row execute function public.prevent_direct_cover_change();

create function public.link_cover_to_book(
  p_book_id uuid,
  p_design_item_id uuid,
  p_share_token text
) returns public.books as $$
declare
  v_row public.books;
begin
  if not exists (select 1 from public.books where id = p_book_id and author_id = auth.uid()) then
    raise exception 'Bạn không sở hữu sách này';
  end if;

  if not exists (
    select 1 from public.design_items
    where id = p_design_item_id and share_token = p_share_token
  ) then
    raise exception 'Share link không đúng hoặc đã bị thu hồi';
  end if;

  -- Cờ tạm trong transaction hiện tại (true ở tham số cuối = local, tự
  -- hết hiệu lực khi transaction kết thúc) — cho phép chính update ngay
  -- dưới đây đi qua được trigger enforce_cover_via_function ở trên.
  perform set_config('vinh.allow_cover_change', 'true', true);

  update public.books set cover_design_item_id = p_design_item_id
    where id = p_book_id
    returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

create function public.regenerate_design_share_token(p_design_item_id uuid)
returns text as $$
declare
  v_new_token text := encode(extensions.gen_random_bytes(24), 'hex');
begin
  update public.design_items
    set share_token = v_new_token
    where id = p_design_item_id and illustrator_id = auth.uid();
  if not found then
    raise exception 'Không tìm thấy, hoặc bạn không phải chủ sở hữu';
  end if;
  return v_new_token;
end;
$$ language plpgsql security definer;

-- --- Storage buckets ---
insert into storage.buckets (id, name, public) values ('design-images', 'design-images', true)
  on conflict (id) do nothing;

create policy "design images are publicly readable"
  on storage.objects for select
  using (bucket_id = 'design-images');

create policy "illustrators upload their own design images"
  on storage.objects for insert
  with check (
    bucket_id = 'design-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "illustrators update their own design images"
  on storage.objects for update
  using (
    bucket_id = 'design-images'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create index if not exists design_items_illustrator_created_idx
  on public.design_items (illustrator_id, created_at desc);

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/08_audio.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 08 — Audio  (08_audio.sql)
-- =======================================================================
-- Phạm vi: audio_narrations + view công khai, tiến độ nghe, bình luận, liên
-- kết chương ↔ audio, bucket audio-narrations, trạng thái bảo hộ nội dung
-- (dùng chung Thiết kế + Audio).
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     audio_narrations, audio_progress, audio_comments, audio_comment_likes,
--     chapter_audio_links, content_protection_status
--   View:
--     public_audio_narrations, audio_comment_like_counts
--   Hàm:
--     increment_audio_play_count, link_audio_to_chapter,
--     regenerate_audio_share_token
--   Storage bucket:
--     audio-narrations
--
-- Gộp từ migration (migrations/archive/):
--   20260901_add_audio_narration_hub_metadata.sql,
--   20260907_add_content_protection_status.sql,
--   20260917_add_design_audio_comments.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql, 07_design.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- --- Kho Audio ---
create table public.audio_narrations (
  id uuid primary key default gen_random_uuid(),
  narrator_id uuid not null references auth.users (id) on delete cascade,
  title text not null,
  audio_url text not null, -- path trong bucket 'audio-narrations'
  duration_seconds integer,
  -- Người nghe chọn ở /audio/new; với audio gắn vào chương sách qua
  -- chapter_audio_links, app tự điền lại từ genre của sách đó thay vì hỏi
  -- 2 lần — xem src/lib/audio/get-audio-catalog.ts. Cùng danh sách giá trị
  -- với books.genre (không dùng chung constraint vì khác bảng).
  genre text,
  play_count integer not null default 0,
  source public.content_source not null default 'independent',
  share_token text not null default encode(extensions.gen_random_bytes(24), 'hex'),
  created_at timestamptz not null default now(),
  constraint audio_narrations_play_count_check check (play_count >= 0),
  constraint audio_narrations_genre_check
    check (genre is null or genre in (
      'Linh dị', 'Cổ tích & Thần thoại', 'Dã sử', 'Trinh thám',
      'Tâm lý - tội phạm', 'Tình cảm', 'Đời sống - Xã hội',
      'Khoa học viễn tưởng', 'Tiên hiệp/ kiếm hiệp', 'Kỳ ảo'
    ))
);

alter table public.audio_narrations enable row level security;

create policy "narrators view their own audio narrations (incl. share token)"
  on public.audio_narrations for select
  using (auth.uid() = narrator_id);

create policy "narrators insert their own audio narrations"
  on public.audio_narrations for insert
  with check (auth.uid() = narrator_id);

create policy "narrators update their own audio narrations"
  on public.audio_narrations for update
  using (auth.uid() = narrator_id);

create policy "narrators delete their own audio narrations"
  on public.audio_narrations for delete
  using (auth.uid() = narrator_id);

create view public.public_audio_narrations as
  select id, narrator_id, title, audio_url, duration_seconds, source, created_at, genre, play_count
  from public.audio_narrations;

-- security definer: tăng play_count an toàn dưới race condition, không
-- cho client tự set bằng bất kỳ số nào — chỉ +1 đúng 1 bản ghi/lần gọi.
-- Không yêu cầu đăng nhập, giống increment_book_view_count.
create function public.increment_audio_play_count(p_audio_narration_id uuid)
returns void as $$
  update public.audio_narrations set play_count = play_count + 1 where id = p_audio_narration_id;
$$ language sql security definer set search_path = public;

grant execute on function public.increment_audio_play_count(uuid) to anon, authenticated;

-- --- "Đang nghe dở" cho Audio hub — cùng shape/lý do với book_progress ở
-- phần 8, nhưng cho audio_narrations thay vì books/chapters: 1 dòng/(user,
-- audio), upsert khi lưu (không phải log append-only). Powers "Audio đang
-- nghe" (dòng updated_at mới nhất) và "Nghe tiếp" (vài dòng kế tiếp) trên
-- /audio bằng dữ liệu thật — không có dòng nào thì không hiện gì, không
-- bịa số. Xem migrations/archive/20260901_add_audio_narration_hub_metadata.sql.
-- Đặt ở đây (sau audio_narrations) thay vì cạnh book_progress vì FK. ---
create table public.audio_progress (
  user_id uuid not null references auth.users (id) on delete cascade,
  audio_narration_id uuid not null references public.audio_narrations (id) on delete cascade,
  position_seconds integer not null default 0,
  updated_at timestamptz not null default now(),
  primary key (user_id, audio_narration_id),
  constraint audio_progress_position_seconds_check check (position_seconds >= 0)
);

alter table public.audio_progress enable row level security;

create policy "users manage their own audio progress"
  on public.audio_progress for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- --- Bình luận cho 1 bản thu audio — cùng cấu trúc design_comments ở
-- trên, khác bảng gốc tham chiếu. Xem
-- migrations/archive/20260917_add_design_audio_comments.sql. ---
create table public.audio_comments (
  id uuid primary key default gen_random_uuid(),
  audio_narration_id uuid not null references public.audio_narrations (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  content text not null check (char_length(trim(content)) > 0),
  parent_comment_id uuid references public.audio_comments (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index audio_comments_audio_narration_id_idx on public.audio_comments (audio_narration_id);
create index audio_comments_parent_idx on public.audio_comments (parent_comment_id) where parent_comment_id is not null;

alter table public.audio_comments enable row level security;

create policy "audio comments are publicly readable"
  on public.audio_comments for select
  using (true);

create policy "users write their own audio comments"
  on public.audio_comments for insert
  with check (auth.uid() = user_id);

create policy "users delete their own audio comments"
  on public.audio_comments for delete
  using (auth.uid() = user_id);

create policy "admins moderate audio comments"
  on public.audio_comments for all
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create table public.audio_comment_likes (
  comment_id uuid not null references public.audio_comments (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);

create index audio_comment_likes_comment_id_idx on public.audio_comment_likes (comment_id);

alter table public.audio_comment_likes enable row level security;

create policy "users manage their own audio comment likes"
  on public.audio_comment_likes for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create view public.audio_comment_like_counts as
  select comment_id, count(*)::integer as like_count
  from public.audio_comment_likes
  group by comment_id;

-- --- Liên kết chương ↔ audio (nhiều-nhiều) ---
-- Bảng này TỰ NÓ không nhạy cảm (không có share_token), nên select công
-- khai được — vấn đề nằm ở việc TẠO dòng mới, không phải xem dòng đã có.
create table public.chapter_audio_links (
  id uuid primary key default gen_random_uuid(),
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  audio_narration_id uuid not null references public.audio_narrations (id) on delete cascade,
  linked_by uuid not null references auth.users (id),
  linked_at timestamptz not null default now(),
  unique (chapter_id, audio_narration_id)
);

alter table public.chapter_audio_links enable row level security;

create policy "audio links are publicly viewable"
  on public.chapter_audio_links for select
  using (true);

-- KHÔNG có policy insert nào ở đây — cố ý. Tạo liên kết chỉ được phép
-- qua hàm link_audio_to_chapter() bên dưới, hàm đó mới là nơi kiểm tra
-- share_token. Nếu chỉ dùng RLS "book author sở hữu chapter" như bản
-- trước, tác giả copy được id công khai là link được luôn — không kiểm
-- tra được liệu diễn viên có thật sự đồng ý hay không.

-- Gỡ liên kết thì không cần xin phép diễn viên (đây là quyền của tác giả
-- với truyện của họ), nên vẫn cho phép DELETE trực tiếp.
create policy "book authors unlink audio from their own chapters"
  on public.chapter_audio_links for delete
  using (exists (
    select 1 from public.chapters c
    join public.books b on b.id = c.book_id
    where c.id = chapter_id and b.author_id = auth.uid()
  ));

-- Hàm DUY NHẤT được phép tạo liên kết — kiểm tra CẢ 2 điều kiện:
-- (1) người gọi sở hữu sách chứa chương này, VÀ
-- (2) share_token khớp đúng với audio_narration đó (chứng minh chủ sở
--     hữu audio đã chủ động chia sẻ link, không phải tác giả tự đoán id).
create function public.link_audio_to_chapter(
  p_chapter_id uuid,
  p_audio_narration_id uuid,
  p_share_token text
) returns public.chapter_audio_links as $$
declare
  v_row public.chapter_audio_links;
begin
  if not exists (
    select 1 from public.chapters c
    join public.books b on b.id = c.book_id
    where c.id = p_chapter_id and b.author_id = auth.uid()
  ) then
    raise exception 'Bạn không sở hữu sách chứa chương này';
  end if;

  if not exists (
    select 1 from public.audio_narrations
    where id = p_audio_narration_id and share_token = p_share_token
  ) then
    raise exception 'Share link không đúng hoặc đã bị thu hồi';
  end if;

  insert into public.chapter_audio_links (chapter_id, audio_narration_id, linked_by)
  values (p_chapter_id, p_audio_narration_id, auth.uid())
  returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

-- Cho diễn viên "thu hồi link" nếu lỡ chia sẻ nhầm, hoặc tác giả không
-- còn hợp tác nữa — sinh token mới, mọi link cũ vẫn hiển thị bình thường
-- (link đã tạo không tự mất) nhưng token cũ không dùng để link thêm được
-- nữa. Giống nút "Get new link" của Google Drive.
create function public.regenerate_audio_share_token(p_audio_narration_id uuid)
returns text as $$
declare
  v_new_token text := encode(extensions.gen_random_bytes(24), 'hex');
begin
  update public.audio_narrations
    set share_token = v_new_token
    where id = p_audio_narration_id and narrator_id = auth.uid();
  if not found then
    raise exception 'Không tìm thấy, hoặc bạn không phải chủ sở hữu';
  end if;
  return v_new_token;
end;
$$ language plpgsql security definer;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('audio-narrations', 'audio-narrations', true, 52428800,
  array['audio/mpeg', 'audio/mp3', 'audio/mp4', 'audio/x-m4a',
        'audio/wav', 'audio/x-wav', 'audio/wave', 'audio/ogg'])
  on conflict (id) do nothing;

create policy "audio narrations are publicly readable"
  on storage.objects for select
  using (bucket_id = 'audio-narrations');

create policy "narrators upload their own audio files"
  on storage.objects for insert
  with check (
    bucket_id = 'audio-narrations'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "narrators update their own audio files"
  on storage.objects for update
  using (
    bucket_id = 'audio-narrations'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- --- Cách app dùng (gợi ý luồng, không phải SQL bắt buộc) ---
--
-- Diễn viên upload độc lập, lấy link để chia sẻ:
--   const { data } = await supabase.from('audio_narrations')
--     .insert({ narrator_id: user.id, title, audio_url, duration_seconds })
--     .select('id, share_token').single();
--   → hiện cho họ: vinh.vn/lien-ket-audio?id=${data.id}&token=${data.share_token}
--   → họ tự copy link này gửi cho tác giả (kênh nào cũng được — chat, email...).
--
-- Tác giả dán link (app tự parse id + token từ URL họ paste vào):
--   const { data, error } = await supabase.rpc('link_audio_to_chapter', {
--     p_chapter_id: chapterId,
--     p_audio_narration_id: parsedId,
--     p_share_token: parsedToken,
--   });
--   // error nếu token sai/đã bị thu hồi, hoặc tác giả không sở hữu chương này.
--
-- Tác giả tự upload từ máy (không qua ai khác) — app làm 2 bước liền
-- nhau trong 1 lần bấm, TỰ CÓ token vì vừa tạo xong nên không cần ai gửi:
--   const { data: item } = await supabase.from('audio_narrations')
--     .insert({ narrator_id: user.id, title, audio_url, source: 'story_upload' })
--     .select('id, share_token').single();
--   await supabase.rpc('link_audio_to_chapter', {
--     p_chapter_id: chapterId,
--     p_audio_narration_id: item.id,
--     p_share_token: item.share_token, // họ vừa tạo, tự có sẵn, không cần dán tay
--   });
--
-- Ảnh bìa dùng đúng logic tương tự với link_cover_to_book().
--
-- Lấy danh sách audio đã link cho 1 chương (để hiện "chọn giọng đọc") —
-- LƯU Ý: join qua view public_audio_narrations, không phải bảng gốc, vì
-- bảng gốc chỉ chủ sở hữu mới select được:
--   select an.*, p.nickname as narrator_name, p.avatar_url
--   from public.chapter_audio_links cal
--   join public.public_audio_narrations an on an.id = cal.audio_narration_id
--   join public.author_public_profiles p on p.id = an.narrator_id
--   where cal.chapter_id = :chapter_id
--   order by cal.linked_at asc;

-- =======================================================================
-- Nếu bạn ĐÃ CHẠY 1 trong 2 bản audio_narrations trước đó (bản có cột
-- chapter_id/status, HOẶC bản không-token vừa rồi) — chạy dọn dẹp sau
-- TRƯỚC khi chạy phần 9 ở trên. An toàn dù bản nào bạn từng chạy, vì
-- toàn bộ dùng IF EXISTS:
--
--   drop trigger if exists enforce_narration_column_ownership on public.audio_narrations;
--   drop trigger if exists enforce_cover_via_function on public.books;
--   drop function if exists public.enforce_narration_column_ownership cascade;
--   drop function if exists public.prevent_direct_cover_change cascade;
--   drop function if exists public.link_audio_to_chapter cascade;
--   drop function if exists public.link_cover_to_book cascade;
--   drop function if exists public.regenerate_audio_share_token cascade;
--   drop function if exists public.regenerate_design_share_token cascade;
--   drop view if exists public.public_audio_narrations cascade;
--   drop view if exists public.public_design_items cascade;
--   drop table if exists public.chapter_audio_links cascade;
--   drop table if exists public.audio_narrations cascade;
--   drop table if exists public.design_items cascade;
--   drop table if exists public.design_albums cascade;
--   drop type if exists public.narration_status cascade;
--   alter table public.books drop column if exists cover_design_item_id;
--   -- book-covers bucket cũ (nếu có) không còn dùng, để nguyên vô hại
--   -- hoặc xoá thủ công qua Dashboard → Storage nếu muốn dọn sạch.
-- =======================================================================


-- --- Trạng thái bảo hộ bản quyền/"không cho AI huấn luyện" thật cho nội
-- dung công khai (ảnh Thiết kế, audio) — xem
-- migrations/archive/20260907_add_content_protection_status.sql để biết vì sao
-- "chapter" (truyện chữ) không có dòng riêng ở bảng này. ---
create table public.content_protection_status (
  id uuid primary key default gen_random_uuid(),
  content_type text not null check (content_type in ('audio', 'design')),
  content_id uuid not null,
  protected boolean not null default true,
  method text not null,
  applied_at timestamptz not null default now(),
  unique (content_type, content_id)
);

alter table public.content_protection_status enable row level security;

create policy "admins view content protection status"
  on public.content_protection_status for select
  using (exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role in ('admin', 'super_admin')
  ));

create index content_protection_status_type_idx
  on public.content_protection_status (content_type);
create index if not exists audio_narrations_narrator_created_idx
  on public.audio_narrations (narrator_id, created_at desc);

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/09_orders_and_services.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 09 — Đơn hàng & dịch vụ (commission)  (09_orders_and_services.sql)
-- =======================================================================
-- Phạm vi: service_listings/samples, danh mục tag, orders + máy trạng thái,
-- share bản thảo, bàn giao file (bucket order-deliverables), hoàn
-- tiền/huỷ/mất liên lạc, đứng tên tác giả thay (ghostwriting), độ uy tín +
-- tranh chấp, thân các hàm RPC Order (12j).
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     service_listings, service_samples, orders, order_events,
--     service_tag_options, service_tag_suggestions,
--     manuscript_access_grants, order_delivered_assets, order_file_requests,
--     order_cancel_requests, author_name_agreements, disputes
--   Hàm:
--     prevent_unfinalize_book, lock_manuscript_grants_on_finalize,
--     create_order, set_order_scope, set_order_brief, confirm_order_brief,
--     record_order_payment, submit_order_draft, approve_order_draft,
--     request_order_revision, deliver_order, confirm_order_received,
--     attach_order_book, request_order_file, resolve_order_file_request,
--     calculate_refund, request_order_cancel, resolve_order_cancel_request,
--     record_order_reminder, record_lost_contact_report,
--     initiate_author_name_agreement, confirm_author_name_agreement,
--     recalculate_trust_score, open_dispute, resolve_dispute
--   Kiểu (enum):
--     service_type, order_status
--   Sequence:
--     order_code_seq
--   Storage bucket:
--     order-deliverables
--   Thêm cột vào bảng của file trước:
--     books.{is_ghostwritten, author_display},
--     profiles.{trust_orders_completed, trust_orders_cancelled_at_fault,
--     trust_off_platform_flags, trust_violations_resolved},
--     direct_messages.flagged_off_platform
--
-- Gộp từ migration (migrations/archive/):
--   20260901_add_ghostwriting_authorship.sql,
--   20260901_add_manuscript_share.sql, 20260901_add_order_cancel_system.sql,
--   20260901_add_order_delivery_assets.sql,
--   20260901_add_order_refund_minimum_table.sql,
--   20260901_add_order_system_core.sql,
--   20260901_add_service_tag_catalog.sql,
--   20260901_add_service_tag_option_metadata.sql,
--   20260901_add_trust_and_disputes.sql,
--   20260910_add_service_commission_status.sql,
--   20260924_enforce_order_payment_amounts.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql, 04_wallet_and_payments.sql,
--   06_social_and_messaging.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 12. Hệ thống giao dịch commission (Order/Escrow) — xem
-- migrations/archive/20260901_add_order_payment_transaction_type.sql,
-- 20260901_add_order_earning_transaction_type.sql,
-- 20260901_add_order_system_core.sql. Phase 1: order_events (nhật ký bất
-- biến) + máy trạng thái Order cơ bản + service_listings/service_samples
-- (Mục 2 đặc tả — tạo cùng lúc cho FK, API/UI quản lý là việc phase sau).
-- CHƯA gồm: hoàn tiền tự động, mất liên lạc, bàn giao chi tiết theo loại
-- hình (Share bản thảo ghostwriting), đứng tên tác giả thay,
-- is_ghostwritten, trust score, phát hiện giao dịch ngoài nền tảng,
-- dispute — các phase sau sẽ thêm section con 12d, 12e, ... nối tiếp.
-- ---------------------------------------------------------------------

create type public.service_type as enum ('illustration', 'voice', 'ghostwriting');

-- 11 trường bắt buộc của Mục 2 đặc tả ánh xạ vào các cột dưới đây: 1 name,
-- 2 scope_description, 3 price_tiers, 4 deposit_pct, 5 delivery_days, 6
-- revisions_max, 7 tags (nhóm theo loại hình, chọn từ danh mục cố định do
-- Nền tảng quản lý — validate ở tầng service, KHÔNG ở DB), 8
-- default_usage_scope, 9 refund_policy, 10 lost_contact_days, 11
-- is_private. is_accepting_orders CHỈ được service layer bật khi đủ
-- 11/11 — xem src/lib/orders/service-listing-service.ts (phase sau).
create table public.service_listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references auth.users (id) on delete cascade,
  service_type public.service_type not null,
  name text not null default '',
  scope_description text not null default '',
  price_tiers jsonb not null default '[]'::jsonb,
  deposit_pct integer,
  delivery_days integer,
  revisions_max integer,
  tags jsonb not null default '{}'::jsonb,
  default_usage_scope text,
  -- null = seller CHƯA tự khai — calculate_refund() (phase sau) dùng bảng
  -- % tối thiểu của Nền tảng làm fallback; số liệu bảng đó CHƯA có.
  refund_policy jsonb,
  lost_contact_days integer not null default 7,
  accepted_content text,
  rejected_content text,
  is_private boolean not null default false,
  is_accepting_orders boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (deposit_pct is null or deposit_pct between 0 and 100)
);

-- Trạng thái "nhận comm" — ĐỘC LẬP với is_accepting_orders (không nằm
-- trong 11 mục bắt buộc để publish). monthly_commission_limit null = seller
-- chưa đặt hạn mức (khi đó is_accepting_commissions không có ý nghĩa gì,
-- route chặn bật). Đếm "đang nhận bao nhiêu comm" theo TỪNG gói riêng —
-- count(*) orders where listing_id=this and status='in_progress', tính
-- trực tiếp lúc đọc, không cache cột riêng. Xem
-- migrations/archive/20260910_add_service_commission_status.sql.
alter table public.service_listings
  add column monthly_commission_limit integer,
  add column is_accepting_commissions boolean not null default false,
  add constraint service_listings_monthly_commission_limit_check
    check (monthly_commission_limit is null or monthly_commission_limit > 0);

alter table public.service_listings enable row level security;

create policy "public can view listings accepting orders"
  on public.service_listings for select
  using (is_accepting_orders = true);

create policy "sellers manage their own listings"
  on public.service_listings for all
  using (auth.uid() = seller_id)
  with check (auth.uid() = seller_id);

create policy "admins view all listings"
  on public.service_listings for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index service_listings_seller_idx on public.service_listings (seller_id);

create table public.service_samples (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.service_listings (id) on delete cascade,
  source text not null default 'upload' check (source in ('upload', 'auto', 'external')),
  file_url text not null,
  unverified_external boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.service_samples enable row level security;

create policy "public can view samples of listings accepting orders"
  on public.service_samples for select
  using (exists (select 1 from public.service_listings l where l.id = listing_id and l.is_accepting_orders = true));

create policy "sellers manage samples of their own listings"
  on public.service_samples for all
  using (exists (select 1 from public.service_listings l where l.id = listing_id and l.seller_id = auth.uid()))
  with check (exists (select 1 from public.service_listings l where l.id = listing_id and l.seller_id = auth.uid()));

create index service_samples_listing_idx on public.service_samples (listing_id);

-- Giữ đủ 8 trạng thái đúng sơ đồ đặc tả (kể cả 'brief_confirmed' và
-- 'deposit_paid' dù thực tế chỉ dừng lại rất ngắn — xem
-- record_order_payment() bên dưới).
create type public.order_status as enum (
  'draft', 'brief_confirmed', 'deposit_paid', 'in_progress', 'delivered', 'completed', 'cancelled', 'disputed'
);

create sequence public.order_code_seq start 2000;

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  code text not null unique default ('DH-' || nextval('public.order_code_seq')),
  buyer_id uuid not null references auth.users (id) on delete restrict,
  seller_id uuid not null references auth.users (id) on delete restrict,
  listing_id uuid not null references public.service_listings (id) on delete restrict,
  status public.order_status not null default 'draft',
  usage_scope text,
  scope_note text,
  brief text not null default '',
  brief_locked_at timestamptz,
  price integer not null,
  paid integer not null default 0,
  deposit_pct integer not null,
  revisions_max integer not null default 2,
  revisions_used integer not null default 0,
  draft_number integer not null default 0,
  drafts_approved integer not null default 0,
  delivered_at timestamptz,
  -- delivered_at + 7 ngày — cron (src/app/api/orders/cron/auto-confirm)
  -- quét cột này.
  auto_confirm_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  -- Nội dung TOS của seller TẠI THỜI ĐIỂM "Bắt đầu giao dịch" — snapshot
  -- thật, không chỉ id.
  tos_snapshot jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  check (buyer_id <> seller_id),
  check (price >= 0 and paid >= 0),
  check (deposit_pct between 0 and 100),
  check (usage_scope is null or usage_scope in ('personal', 'commercial_limited', 'commercial_full'))
);

alter table public.orders enable row level security;

create policy "order parties view their own orders"
  on public.orders for select
  using (auth.uid() = buyer_id or auth.uid() = seller_id);

create policy "admins view all orders"
  on public.orders for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

-- Không có policy insert/update cho "authenticated" — mọi thay đổi trạng
-- thái qua các hàm security definer bên dưới, giống public.transactions.

create index orders_buyer_idx on public.orders (buyer_id);
create index orders_seller_idx on public.orders (seller_id);
create index orders_auto_confirm_idx on public.orders (auto_confirm_at) where status = 'delivered';

-- Nhật ký bất biến — created_at do server sinh, không nhận timestamp từ
-- client.
create table public.order_events (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  event_type text not null,
  actor_id uuid references auth.users (id),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.order_events enable row level security;

create policy "order parties view their own order events"
  on public.order_events for select
  using (exists (
    select 1 from public.orders o
    where o.id = order_id and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
  ));

create policy "admins view all order events"
  on public.order_events for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index order_events_order_idx on public.order_events (order_id, created_at);

-- Hàm máy trạng thái — mỗi hành động 1 hàm riêng, không có hàm "update
-- status trần" nào được phép gọi trực tiếp từ route. Thân đầy đủ 10 hàm
-- (create_order, set_order_scope, set_order_brief, confirm_order_brief,
-- record_order_payment, submit_order_draft, approve_order_draft,
-- request_order_revision, deliver_order, confirm_order_received) nằm ở
-- phần 12j (sau 12i) — đặt sau cùng để mọi bảng/cột order mà chúng dùng
-- đã tồn tại. Gốc: migrations/archive/20260901_add_order_system_core.sql;
-- record_order_payment() là bản của
-- migrations/archive/20260924_enforce_order_payment_amounts.sql (lần trả đầu phải
-- >= round(price * deposit_pct / 100), tổng đã trả không vượt price).

-- 12d. Danh mục tag cố định cho service_listings (Mục 2.2 đặc tả) — xem
-- migrations/archive/20260901_add_service_tag_catalog.sql,
-- scripts/seed_service_tag_options.sql (dữ liệu seed). tier/rule/multi/
-- optional/warn_text thêm bởi migrations/archive/20260901_add_service_tag_option_metadata.sql
-- (đối chiếu lại TAG_GROUPS/VOICE_GROUPS trong Vịnh Cá nhân.dc.html).
create table public.service_tag_options (
  id uuid primary key default gen_random_uuid(),
  service_type public.service_type not null,
  group_key text not null,
  group_label text not null,
  label text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  tier text,
  rule text,
  multi boolean not null default true,
  optional boolean not null default false,
  warn_text text,
  unique (service_type, group_key, label)
);

alter table public.service_tag_options enable row level security;

create policy "public can view tag options"
  on public.service_tag_options for select
  using (true);

create index service_tag_options_lookup_idx on public.service_tag_options (service_type, group_key, sort_order);

create table public.service_tag_suggestions (
  id uuid primary key default gen_random_uuid(),
  submitted_by uuid not null references auth.users (id) on delete cascade,
  service_type public.service_type not null,
  group_key text not null,
  label text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  resolved_by uuid references auth.users (id),
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.service_tag_suggestions enable row level security;

create policy "users view their own tag suggestions"
  on public.service_tag_suggestions for select
  using (auth.uid() = submitted_by);

create policy "admins view all tag suggestions"
  on public.service_tag_suggestions for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index service_tag_suggestions_status_idx on public.service_tag_suggestions (status, created_at);

-- Cờ riêng-tư MỖI ĐƠN (khác is_private của service_listings) — 1 đơn đã
-- completed có được dùng làm sample tự động (Mục 2.2 sample_source='auto')
-- hay không. Mặc định false.
alter table public.orders add column is_private boolean not null default false;

-- 12e. Share bản thảo kiểu Drive (tổng quát cho MỌI truyện ở "Viết
-- truyện", không chỉ ghostwriting) + "Hoàn thiện" — xem
-- migrations/archive/20260901_add_manuscript_share.sql. finalized_at đã gộp vào
-- GRANT UPDATE của books ở trên (phần 3). Cột finalized_at khai báo sẵn
-- trong CREATE TABLE public.books (phần 3).

create function public.prevent_unfinalize_book()
returns trigger as $$
begin
  if old.finalized_at is not null and new.finalized_at is null then
    raise exception 'Không thể bỏ trạng thái Hoàn thiện của một truyện đã hoàn thiện.';
  end if;
  return new;
end;
$$ language plpgsql;

create trigger prevent_unfinalize_book_trigger
  before update on public.books
  for each row execute function public.prevent_unfinalize_book();

-- Tối đa 1 grant ĐANG HOẠT ĐỘNG/book — ép ở tầng DB qua partial unique
-- index, đúng ràng buộc "chỉ 1 tài khoản". order_id chỉ có giá trị khi
-- share phát sinh từ 1 đơn ghostwriting (route attach-book).
create table public.manuscript_access_grants (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  order_id uuid references public.orders (id),
  granted_to_user_id uuid not null references auth.users (id) on delete cascade,
  granted_by_user_id uuid not null references auth.users (id),
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  locked_at timestamptz,
  check (granted_to_user_id <> granted_by_user_id)
);

create unique index manuscript_access_grants_one_active_idx
  on public.manuscript_access_grants (book_id)
  where revoked_at is null and locked_at is null;

alter table public.manuscript_access_grants enable row level security;

create policy "granter and grantee view their own grants"
  on public.manuscript_access_grants for select
  using (auth.uid() = granted_by_user_id or auth.uid() = granted_to_user_id);

create policy "book owner grants access"
  on public.manuscript_access_grants for insert
  with check (
    auth.uid() = granted_by_user_id
    and exists (select 1 from public.books b where b.id = book_id and b.author_id = auth.uid() and b.finalized_at is null)
  );

create policy "book owner revokes access before finalized"
  on public.manuscript_access_grants for update
  using (auth.uid() = granted_by_user_id and locked_at is null)
  with check (auth.uid() = granted_by_user_id and locked_at is null);

grant update (revoked_at) on public.manuscript_access_grants to authenticated;

create index manuscript_access_grants_book_idx on public.manuscript_access_grants (book_id);
create index manuscript_access_grants_grantee_idx on public.manuscript_access_grants (granted_to_user_id) where revoked_at is null;

-- Tự động khóa TOÀN BỘ grant đang hoạt động của 1 book khi "Hoàn thiện" —
-- không route nào tự set locked_at trực tiếp được (không nằm trong GRANT
-- ở trên).
create function public.lock_manuscript_grants_on_finalize()
returns trigger as $$
begin
  if new.finalized_at is not null and old.finalized_at is null then
    update public.manuscript_access_grants
      set locked_at = now()
      where book_id = new.id and revoked_at is null and locked_at is null;
  end if;
  return new;
end;
$$ language plpgsql security definer;

create trigger lock_manuscript_grants_on_finalize_trigger
  after update on public.books
  for each row execute function public.lock_manuscript_grants_on_finalize();

-- Order biết đang viết cho truyện nào — chỉ đơn ghostwriting mới gắn.
alter table public.orders add column book_id uuid references public.books (id);

-- attach_order_book(): thân hàm ở phần 12j (bản cuối từ
-- migrations/archive/20260901_add_ghostwriting_authorship.sql).

-- 12f. Bàn giao illustration/voice (Mục 4.1-4.2 đặc tả) — xem
-- migrations/archive/20260901_add_order_delivery_assets.sql. ghostwriting đã
-- xong ở phần 12e (manuscript_access_grants).
insert into storage.buckets (id, name, public)
values ('order-deliverables', 'order-deliverables', false)
on conflict (id) do nothing;

create policy "order parties read their deliverables"
  on storage.objects for select
  using (
    bucket_id = 'order-deliverables'
    and exists (
      select 1 from public.orders o
      where o.id::text = (storage.foldername(name))[1]
        and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
    )
  );

create table public.order_delivered_assets (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  kind text not null check (kind in ('illustration_preview', 'illustration_original', 'voice_stream', 'voice_original')),
  storage_path text not null,
  created_at timestamptz not null default now()
);

alter table public.order_delivered_assets enable row level security;

create policy "order parties view their delivered assets"
  on public.order_delivered_assets for select
  using (exists (
    select 1 from public.orders o
    where o.id = order_id and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
  ));

create policy "admins view all delivered assets"
  on public.order_delivered_assets for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index order_delivered_assets_order_idx on public.order_delivered_assets (order_id);

create table public.order_file_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  requested_by uuid not null references auth.users (id),
  status text not null default 'pending' check (status in ('pending', 'agreed', 'declined')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.order_file_requests enable row level security;

create policy "order parties view their file requests"
  on public.order_file_requests for select
  using (exists (
    select 1 from public.orders o
    where o.id = order_id and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
  ));

create index order_file_requests_order_idx on public.order_file_requests (order_id, status);

-- request_order_file()/resolve_order_file_request(): thân hàm ở phần 12j
-- (từ migrations/archive/20260901_add_order_delivery_assets.sql).

-- 12g. Tính hoàn tiền + Mất liên lạc (Mục 5.1, 5.4 đặc tả) — xem
-- migrations/archive/20260901_add_order_refund_transaction_type.sql,
-- 20260901_add_order_cancel_system.sql. QUAN TRỌNG: từ đây
-- service_listings.refund_policy PHẢI là object 4 key cố định
-- ({"before_draft":70,"draft_pending":40,"draft_approved":15,"delivered":0})
-- thay vì mảng tự do đã mô tả ở phần 12d — xem ghi chú đầu file migration
-- 20260901_add_order_cancel_system.sql. calculate_refund() sau đó được
-- CREATE OR REPLACE bởi migrations/archive/20260901_add_order_refund_minimum_table.sql
-- để thêm bảng % SÀN của Nền tảng khi seller chưa tự khai — vế
-- seller-fault KHÔNG còn là hằng số 100% (bảng sàn thật: 100/90/70/100
-- theo mốc), sửa lại giả định ban đầu chưa được xác nhận.
create table public.order_cancel_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  requested_by uuid not null references auth.users (id),
  cancelled_by text not null check (cancelled_by in ('buyer', 'seller')),
  refund_amount integer not null,
  status text not null default 'pending' check (status in ('pending', 'agreed', 'declined')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.order_cancel_requests enable row level security;

create policy "order parties view their cancel requests"
  on public.order_cancel_requests for select
  using (exists (
    select 1 from public.orders o
    where o.id = order_id and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
  ));

create index order_cancel_requests_order_idx on public.order_cancel_requests (order_id, status);

-- calculate_refund()/request_order_cancel()/resolve_order_cancel_request()/
-- record_order_reminder()/record_lost_contact_report(): thân hàm ở phần
-- 12j (gốc migrations/archive/20260901_add_order_cancel_system.sql).

-- 12h. Đứng tên tác giả thay + is_ghostwritten/author_display (Module 5+6
-- đặc tả, yêu cầu bổ sung #2) — xem
-- migrations/archive/20260901_add_ghostwriting_authorship.sql.
alter table public.books
  add column is_ghostwritten boolean not null default false,
  add column author_display text not null default 'pen_name'
    check (author_display in ('pen_name', 'anonymous', 'customer_name', 'co_authorship'));

-- 2 cột này KHÔNG nằm trong GRANT UPDATE của books (phần 3) — chỉ đổi
-- được qua confirm_author_name_agreement()/attach_order_book() (security
-- definer), không client nào PATCH thẳng qua REST API.

-- Mỗi Order ghostwriting tối đa 1 thỏa thuận — 2 bên xác nhận ĐỘC LẬP
-- (không phải request/resolve), bất biến sau khi đủ 2 xác nhận.
create table public.author_name_agreements (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders (id),
  book_id uuid not null references public.books (id),
  ghostwriter_id uuid not null references auth.users (id),
  ghostwriter_confirmed_at timestamptz,
  ghostwriter_statement_text text,
  customer_id uuid not null references auth.users (id),
  customer_confirmed_at timestamptz,
  customer_statement_text text,
  author_display_choice text not null check (author_display_choice in ('customer_name', 'co_authorship')),
  ghostwriter_sample_visible boolean not null default false,
  customer_profile_visible boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.author_name_agreements enable row level security;

create policy "ghostwriter and customer view their own agreement"
  on public.author_name_agreements for select
  using (auth.uid() = ghostwriter_id or auth.uid() = customer_id);

create index author_name_agreements_book_idx on public.author_name_agreements (book_id);

-- initiate_author_name_agreement()/confirm_author_name_agreement(): thân
-- hàm ở phần 12j (từ migrations/archive/20260901_add_ghostwriting_authorship.sql).
-- attach_order_book() (phần 12e) được CREATE OR REPLACE trong migration đó
-- để thêm dòng set is_ghostwritten=true — phần 12j chép bản đó.

-- 12i. Độ uy tín + phát hiện giao dịch ngoài nền tảng + Tranh chấp
-- (Module 7, 8, 9 đặc tả) — xem migrations/archive/20260901_add_trust_and_disputes.sql.
alter table public.profiles
  add column trust_orders_completed integer not null default 0,
  add column trust_orders_cancelled_at_fault integer not null default 0,
  add column trust_off_platform_flags integer not null default 0,
  add column trust_violations_resolved integer not null default 0;

alter table public.direct_messages add column flagged_off_platform boolean not null default false;

create table public.disputes (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id),
  reporter_id uuid not null references auth.users (id),
  reason_category text not null,
  description text not null,
  status text not null default 'open' check (status in ('open', 'resolved')),
  evidence_snapshot jsonb not null default '{}'::jsonb,
  resolution_note text,
  at_fault_user_id uuid references auth.users (id),
  resolved_by uuid references auth.users (id),
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.disputes enable row level security;

create policy "order parties view their disputes"
  on public.disputes for select
  using (exists (
    select 1 from public.orders o
    where o.id = order_id and (auth.uid() = o.buyer_id or auth.uid() = o.seller_id)
  ));

create policy "admins view all disputes"
  on public.disputes for select
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('admin', 'super_admin')));

create index disputes_order_idx on public.disputes (order_id);
create index disputes_status_idx on public.disputes (status, created_at);

-- recalculate_trust_score()/open_dispute()/resolve_dispute(): thân hàm ở
-- phần 12j ngay dưới (từ migrations/archive/20260901_add_trust_and_disputes.sql).
-- confirm_order_received() (phần 12c) và resolve_order_cancel_request()
-- (phần 12g) được CREATE OR REPLACE trong migration đó để gọi thêm
-- recalculate_trust_score() tường minh — phần 12j chép bản đó.

-- ---------------------------------------------------------------------
-- 12j. Thân hàm RPC của hệ thống Order (phần 12c–12i) — trước đây chỉ có
-- ghi chú "xem migration… không lặp lại thân hàm", nay chép đầy đủ BẢN
-- CUỐI của từng hàm để file này tự dựng lại được toàn bộ schema trên 1
-- project trống. Mỗi hàm ghi rõ bản cuối lấy từ migration nào. Tất cả là
-- plpgsql security definer, CHỈ service_role được EXECUTE (route gọi qua
-- createServiceRoleClient()).
-- ---------------------------------------------------------------------

-- --- 12c. Máy trạng thái đơn hàng ---

-- create_order(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.create_order(
  p_buyer_id uuid,
  p_seller_id uuid,
  p_listing_id uuid,
  p_price integer,
  p_deposit_pct integer,
  p_revisions_max integer,
  p_tos_snapshot jsonb
) returns public.orders as $$
declare
  v_row public.orders;
begin
  insert into public.orders (buyer_id, seller_id, listing_id, price, deposit_pct, revisions_max, tos_snapshot)
  values (p_buyer_id, p_seller_id, p_listing_id, p_price, p_deposit_pct, p_revisions_max, p_tos_snapshot)
  returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (v_row.id, 'order_created', p_buyer_id, jsonb_build_object('listing_id', p_listing_id));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.create_order from public, anon, authenticated;
grant execute on function public.create_order to service_role;

-- set_order_scope(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.set_order_scope(
  p_order_id uuid,
  p_actor_id uuid,
  p_usage_scope text,
  p_scope_note text default null
) returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer selects usage scope'; end if;
  if v_row.status not in ('draft', 'brief_confirmed') then
    raise exception 'Cannot change usage scope in status %', v_row.status;
  end if;

  update public.orders set usage_scope = p_usage_scope, scope_note = p_scope_note
    where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'scope_selected', p_actor_id, jsonb_build_object('usage_scope', p_usage_scope));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.set_order_scope from public, anon, authenticated;
grant execute on function public.set_order_scope to service_role;

-- set_order_brief(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.set_order_brief(p_order_id uuid, p_actor_id uuid, p_brief text)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer edits the brief'; end if;
  if v_row.status <> 'draft' then raise exception 'Brief is locked once past draft, status is %', v_row.status; end if;

  update public.orders set brief = p_brief where id = p_order_id returning * into v_row;
  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.set_order_brief from public, anon, authenticated;
grant execute on function public.set_order_brief to service_role;

-- confirm_order_brief(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.confirm_order_brief(p_order_id uuid, p_actor_id uuid)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer confirms the brief'; end if;
  if v_row.status <> 'draft' then raise exception 'Order must be in draft to confirm brief, is %', v_row.status; end if;
  if v_row.usage_scope is null then raise exception 'Usage scope must be selected before confirming brief'; end if;
  if btrim(v_row.brief) = '' then raise exception 'Brief is empty'; end if;

  update public.orders set status = 'brief_confirmed', brief_locked_at = now()
    where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id)
  values (p_order_id, 'brief_confirmed', p_actor_id);

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.confirm_order_brief from public, anon, authenticated;
grant execute on function public.confirm_order_brief to service_role;

-- record_order_payment(): bản cuối từ migrations/archive/20260924_enforce_order_payment_amounts.sql.
create function public.record_order_payment(p_order_id uuid, p_actor_id uuid, p_amount integer)
returns public.orders as $$
declare
  v_row public.orders;
  v_min_deposit integer;
begin
  if p_amount <= 0 then raise exception 'Payment amount must be positive'; end if;

  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer pays'; end if;
  if v_row.status not in ('brief_confirmed', 'deposit_paid', 'in_progress') then
    raise exception 'Cannot pay in status %', v_row.status;
  end if;

  -- Kiểm tra dưới khoá hàng (for update ở trên) — 2 request song song không
  -- cùng lọt qua được giới hạn giá.
  if v_row.paid + p_amount > v_row.price then
    raise exception 'Payment exceeds order price (remaining %)', v_row.price - v_row.paid;
  end if;
  if v_row.status = 'brief_confirmed' then
    v_min_deposit := round(v_row.price * v_row.deposit_pct / 100.0)::integer;
    if p_amount < v_min_deposit then
      raise exception 'Deposit must be at least %', v_min_deposit;
    end if;
  end if;

  perform public.apply_transaction(
    p_user_id => p_actor_id, p_type => 'order_payment', p_amount => -p_amount,
    p_reference_type => 'order', p_reference_id => p_order_id
  );

  update public.orders set paid = paid + p_amount where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'payment_received', p_actor_id, jsonb_build_object('amount', p_amount));

  if v_row.status = 'brief_confirmed' then
    update public.orders set status = 'deposit_paid' where id = p_order_id returning * into v_row;
    insert into public.order_events (order_id, event_type, actor_id, payload)
    values (p_order_id, 'deposit_paid', p_actor_id, jsonb_build_object('amount', p_amount));

    update public.orders set status = 'in_progress' where id = p_order_id returning * into v_row;
    insert into public.order_events (order_id, event_type, actor_id)
    values (p_order_id, 'work_started', null);
  end if;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.record_order_payment from public, anon, authenticated;
grant execute on function public.record_order_payment to service_role;

-- submit_order_draft(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.submit_order_draft(p_order_id uuid, p_actor_id uuid, p_asset jsonb)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.seller_id <> p_actor_id then raise exception 'Only the seller submits a draft'; end if;
  if v_row.status <> 'in_progress' then raise exception 'Order must be in_progress to submit a draft, is %', v_row.status; end if;

  update public.orders set draft_number = draft_number + 1 where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'draft_submitted', p_actor_id, jsonb_build_object('draft_number', v_row.draft_number) || coalesce(p_asset, '{}'::jsonb));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.submit_order_draft from public, anon, authenticated;
grant execute on function public.submit_order_draft to service_role;

-- approve_order_draft(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.approve_order_draft(p_order_id uuid, p_actor_id uuid)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer approves a draft'; end if;
  if v_row.status <> 'in_progress' then raise exception 'Order must be in_progress, is %', v_row.status; end if;
  if v_row.draft_number <= v_row.drafts_approved then raise exception 'No unapproved draft to approve'; end if;

  update public.orders set drafts_approved = draft_number where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'draft_approved', p_actor_id, jsonb_build_object('draft_number', v_row.draft_number));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.approve_order_draft from public, anon, authenticated;
grant execute on function public.approve_order_draft to service_role;

-- request_order_revision(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.request_order_revision(p_order_id uuid, p_actor_id uuid, p_note text default null)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer requests a revision'; end if;
  if v_row.status <> 'in_progress' then raise exception 'Order must be in_progress, is %', v_row.status; end if;
  if v_row.revisions_used >= v_row.revisions_max then raise exception 'No revisions remaining'; end if;

  update public.orders set revisions_used = revisions_used + 1 where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'revision_requested', p_actor_id, jsonb_build_object('note', p_note));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.request_order_revision from public, anon, authenticated;
grant execute on function public.request_order_revision to service_role;

-- deliver_order(): bản cuối từ migrations/archive/20260901_add_order_system_core.sql.
create function public.deliver_order(p_order_id uuid, p_actor_id uuid, p_asset jsonb default '{}'::jsonb)
returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if v_row.seller_id <> p_actor_id then raise exception 'Only the seller delivers'; end if;
  if v_row.status <> 'in_progress' then raise exception 'Order must be in_progress to deliver, is %', v_row.status; end if;

  update public.orders
    set status = 'delivered', delivered_at = now(), auto_confirm_at = now() + interval '7 days'
    where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'delivered', p_actor_id, p_asset);

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.deliver_order from public, anon, authenticated;
grant execute on function public.deliver_order to service_role;

-- confirm_order_received(): bản cuối từ migrations/archive/20260901_add_trust_and_disputes.sql.
create function public.confirm_order_received(
  p_order_id uuid, p_actor_id uuid default null, p_is_system boolean default false, p_hold_days integer default 4
) returns public.orders as $$
declare
  v_row public.orders;
begin
  select * into v_row from public.orders where id = p_order_id for update;
  if v_row is null then raise exception 'Order % not found', p_order_id; end if;
  if not p_is_system and v_row.buyer_id <> p_actor_id then raise exception 'Only the buyer confirms receipt'; end if;
  if v_row.status <> 'delivered' then raise exception 'Order must be delivered to confirm, is %', v_row.status; end if;

  perform public.apply_transaction(
    p_user_id => v_row.seller_id, p_type => 'order_earning', p_amount => v_row.paid,
    p_reference_type => 'order', p_reference_id => p_order_id,
    p_status => 'pending', p_available_at => now() + (p_hold_days || ' days')::interval
  );

  update public.orders set status = 'completed', completed_at = now()
    where id = p_order_id returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id)
  values (p_order_id, case when p_is_system then 'auto_confirmed_by_system' else 'buyer_confirmed' end,
          case when p_is_system then null else p_actor_id end);

  perform public.recalculate_trust_score(v_row.buyer_id);
  perform public.recalculate_trust_score(v_row.seller_id);

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.confirm_order_received from public, anon, authenticated;
grant execute on function public.confirm_order_received to service_role;

-- --- 12e. Gắn truyện vào đơn ghostwriting ---

-- attach_order_book(): bản cuối từ migrations/archive/20260901_add_ghostwriting_authorship.sql.
create function public.attach_order_book(p_order_id uuid, p_actor_id uuid, p_book_id uuid)
returns public.orders as $$
declare
  v_order public.orders;
  v_book public.books;
  v_listing_type public.service_type;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.seller_id <> p_actor_id then raise exception 'Only the seller attaches a manuscript'; end if;
  if v_order.status = 'completed' or v_order.status = 'cancelled' then
    raise exception 'Cannot attach a manuscript to a closed order';
  end if;

  select service_type into v_listing_type from public.service_listings where id = v_order.listing_id;
  if v_listing_type <> 'ghostwriting' then
    raise exception 'Only ghostwriting orders can attach a manuscript';
  end if;

  select * into v_book from public.books where id = p_book_id;
  if v_book is null or v_book.author_id <> p_actor_id then
    raise exception 'Book % not found or not owned by seller', p_book_id;
  end if;

  update public.orders set book_id = p_book_id where id = p_order_id returning * into v_order;
  update public.books set is_ghostwritten = true where id = p_book_id;

  begin
    insert into public.manuscript_access_grants (book_id, order_id, granted_to_user_id, granted_by_user_id)
    values (p_book_id, p_order_id, v_order.buyer_id, p_actor_id);
  exception when unique_violation then
    raise exception 'Truyện này đang được chia sẻ cho một tài khoản khác — gỡ chia sẻ cũ (mục Viết truyện) trước khi gắn vào đơn này.';
  end;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'book_attached', p_actor_id, jsonb_build_object('book_id', p_book_id));

  return v_order;
end;
$$ language plpgsql security definer;

revoke execute on function public.attach_order_book from public, anon, authenticated;
grant execute on function public.attach_order_book to service_role;

-- --- 12f. Bàn giao file gốc ---

-- request_order_file(): bản cuối từ migrations/archive/20260901_add_order_delivery_assets.sql.
create function public.request_order_file(p_order_id uuid, p_actor_id uuid)
returns public.order_file_requests as $$
declare
  v_order public.orders;
  v_row public.order_file_requests;
begin
  select * into v_order from public.orders where id = p_order_id;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.buyer_id <> p_actor_id and v_order.seller_id <> p_actor_id then
    raise exception 'Only order parties can request the original file';
  end if;
  if exists (select 1 from public.order_file_requests where order_id = p_order_id and status = 'pending') then
    raise exception 'A file request is already pending for this order';
  end if;

  insert into public.order_file_requests (order_id, requested_by) values (p_order_id, p_actor_id) returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id)
  values (p_order_id, 'file_request_created', p_actor_id);

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.request_order_file from public, anon, authenticated;
grant execute on function public.request_order_file to service_role;

-- resolve_order_file_request(): bản cuối từ migrations/archive/20260901_add_order_delivery_assets.sql.
create function public.resolve_order_file_request(p_request_id uuid, p_actor_id uuid, p_agree boolean)
returns public.order_file_requests as $$
declare
  v_req public.order_file_requests;
  v_order public.orders;
begin
  select * into v_req from public.order_file_requests where id = p_request_id for update;
  if v_req is null or v_req.status <> 'pending' then raise exception 'Request % not found or already resolved', p_request_id; end if;

  select * into v_order from public.orders where id = v_req.order_id;
  if p_actor_id <> v_order.buyer_id and p_actor_id <> v_order.seller_id then
    raise exception 'Only order parties can resolve a file request';
  end if;
  if p_actor_id = v_req.requested_by then
    raise exception 'The requester cannot resolve their own request — the OTHER party must agree';
  end if;

  update public.order_file_requests
    set status = case when p_agree then 'agreed' else 'declined' end, resolved_at = now()
    where id = p_request_id
    returning * into v_req;

  insert into public.order_events (order_id, event_type, actor_id)
  values (v_req.order_id, case when p_agree then 'file_request_agreed' else 'file_request_declined' end, p_actor_id);

  return v_req;
end;
$$ language plpgsql security definer;

revoke execute on function public.resolve_order_file_request from public, anon, authenticated;
grant execute on function public.resolve_order_file_request to service_role;

-- --- 12g. Hoàn tiền / huỷ đơn / mất liên lạc ---

-- calculate_refund(): bản cuối từ migrations/archive/20260901_add_order_refund_minimum_table.sql.
create function public.calculate_refund(p_order_id uuid, p_cancelled_by text)
returns jsonb as $$
declare
  v_order public.orders;
  v_policy jsonb;
  v_stage text;
  v_pct integer;
  v_refund integer;
  v_used_platform_minimum boolean := false;
begin
  select * into v_order from public.orders where id = p_order_id;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if p_cancelled_by not in ('buyer', 'seller') then raise exception 'cancelled_by must be buyer or seller'; end if;

  if exists (select 1 from public.order_events where order_id = p_order_id and event_type = 'delivered') then
    v_stage := 'delivered';
  elsif exists (select 1 from public.order_events where order_id = p_order_id and event_type = 'draft_approved') then
    v_stage := 'draft_approved';
  elsif exists (select 1 from public.order_events where order_id = p_order_id and event_type = 'draft_submitted') then
    v_stage := 'draft_pending';
  else
    v_stage := 'before_draft';
  end if;

  select refund_policy into v_policy from public.service_listings where id = v_order.listing_id;

  if p_cancelled_by = 'buyer' then
    if v_policy is not null and (v_policy ? v_stage) then
      v_pct := (v_policy ->> v_stage)::integer;
    else
      v_used_platform_minimum := true;
      v_pct := case v_stage
        when 'before_draft' then 100
        when 'draft_pending' then 70
        when 'draft_approved' then 40
        when 'delivered' then 10
      end;
    end if;
  else
    -- seller-fault: seller đã tự khai policy nào đó -> vẫn hoàn 100% cố
    -- định (quy ước cũ, luôn >= sàn nên hợp lệ). Chưa khai gì -> áp đúng
    -- bảng sàn seller-fault ở trên (KHÔNG còn hằng số 100% nữa).
    if v_policy is not null then
      v_pct := 100;
    else
      v_used_platform_minimum := true;
      v_pct := case v_stage
        when 'before_draft' then 100
        when 'draft_pending' then 90
        when 'draft_approved' then 70
        when 'delivered' then 100
      end;
    end if;
  end if;

  v_refund := round(v_order.paid * v_pct / 100.0)::integer;

  return jsonb_build_object(
    'stage', v_stage,
    'pct', v_pct,
    'refund_amount', v_refund,
    'seller_amount', v_order.paid - v_refund,
    'cancelled_by', p_cancelled_by,
    -- true = số này lấy từ bảng sàn Nền tảng (seller chưa tự khai đủ cho
    -- mốc/vai trò này), không phải từ TOS riêng của seller — hiển thị rõ
    -- cho 2 bên biết nguồn gốc con số (xem order-card.tsx).
    'used_platform_minimum', v_used_platform_minimum
  );
end;
$$ language plpgsql stable;

revoke execute on function public.calculate_refund from public, anon, authenticated;
grant execute on function public.calculate_refund to service_role;

-- request_order_cancel(): bản cuối từ migrations/archive/20260901_add_order_cancel_system.sql.
create function public.request_order_cancel(p_order_id uuid, p_actor_id uuid)
returns public.order_cancel_requests as $$
declare
  v_order public.orders;
  v_cancelled_by text;
  v_calc jsonb;
  v_row public.order_cancel_requests;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.buyer_id <> p_actor_id and v_order.seller_id <> p_actor_id then
    raise exception 'Only order parties can request cancellation';
  end if;
  if v_order.status in ('completed', 'cancelled') then
    raise exception 'Cannot cancel a closed order';
  end if;
  if exists (select 1 from public.order_cancel_requests where order_id = p_order_id and status = 'pending') then
    raise exception 'A cancel request is already pending for this order';
  end if;

  v_cancelled_by := case when p_actor_id = v_order.buyer_id then 'buyer' else 'seller' end;
  v_calc := public.calculate_refund(p_order_id, v_cancelled_by);

  insert into public.order_cancel_requests (order_id, requested_by, cancelled_by, refund_amount)
  values (p_order_id, p_actor_id, v_cancelled_by, (v_calc ->> 'refund_amount')::integer)
  returning * into v_row;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'cancel_requested', p_actor_id, v_calc);

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.request_order_cancel from public, anon, authenticated;
grant execute on function public.request_order_cancel to service_role;

-- resolve_order_cancel_request(): bản cuối từ migrations/archive/20260901_add_trust_and_disputes.sql.
create function public.resolve_order_cancel_request(p_request_id uuid, p_actor_id uuid, p_agree boolean)
returns public.orders as $$
declare
  v_req public.order_cancel_requests;
  v_order public.orders;
begin
  select * into v_req from public.order_cancel_requests where id = p_request_id for update;
  if v_req is null or v_req.status <> 'pending' then
    raise exception 'Request % not found or already resolved', p_request_id;
  end if;

  select * into v_order from public.orders where id = v_req.order_id for update;
  if p_actor_id <> v_order.buyer_id and p_actor_id <> v_order.seller_id then
    raise exception 'Only order parties can resolve a cancel request';
  end if;
  if p_actor_id = v_req.requested_by then
    raise exception 'The requester cannot resolve their own request — the OTHER party must agree';
  end if;

  if not p_agree then
    update public.order_cancel_requests set status = 'declined', resolved_at = now() where id = p_request_id;
    insert into public.order_events (order_id, event_type, actor_id)
    values (v_req.order_id, 'cancel_declined', p_actor_id);
    return v_order;
  end if;

  if v_req.refund_amount > 0 then
    perform public.apply_transaction(
      p_user_id => v_order.buyer_id, p_type => 'order_refund', p_amount => v_req.refund_amount,
      p_reference_type => 'order', p_reference_id => v_order.id
    );
  end if;

  update public.order_cancel_requests set status = 'agreed', resolved_at = now() where id = p_request_id;
  update public.orders set status = 'cancelled', cancelled_at = now() where id = v_order.id returning * into v_order;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (
    v_order.id, 'cancelled', p_actor_id,
    jsonb_build_object('refund_amount', v_req.refund_amount, 'cancelled_by', v_req.cancelled_by)
  );

  perform public.recalculate_trust_score(case when v_req.cancelled_by = 'buyer' then v_order.buyer_id else v_order.seller_id end);

  return v_order;
end;
$$ language plpgsql security definer;

revoke execute on function public.resolve_order_cancel_request from public, anon, authenticated;
grant execute on function public.resolve_order_cancel_request to service_role;

-- record_order_reminder(): bản cuối từ migrations/archive/20260901_add_order_cancel_system.sql.
create function public.record_order_reminder(p_order_id uuid, p_actor_id uuid, p_target_user_id uuid)
returns public.order_events as $$
declare
  v_order public.orders;
  v_row public.order_events;
begin
  select * into v_order from public.orders where id = p_order_id;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.buyer_id <> p_actor_id and v_order.seller_id <> p_actor_id then
    raise exception 'Only order parties can send a reminder';
  end if;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'reminder_sent', p_actor_id, jsonb_build_object('target_user_id', p_target_user_id))
  returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.record_order_reminder from public, anon, authenticated;
grant execute on function public.record_order_reminder to service_role;

-- record_lost_contact_report(): bản cuối từ migrations/archive/20260901_add_order_cancel_system.sql.
create function public.record_lost_contact_report(p_order_id uuid, p_actor_id uuid)
returns public.order_events as $$
declare
  v_order public.orders;
  v_row public.order_events;
begin
  select * into v_order from public.orders where id = p_order_id;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.buyer_id <> p_actor_id and v_order.seller_id <> p_actor_id then
    raise exception 'Only order parties can report lost contact';
  end if;

  insert into public.order_events (order_id, event_type, actor_id)
  values (p_order_id, 'lost_contact_reported', p_actor_id)
  returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.record_lost_contact_report from public, anon, authenticated;
grant execute on function public.record_lost_contact_report to service_role;

-- --- 12h. Thỏa thuận đứng tên tác giả ---

-- initiate_author_name_agreement(): bản cuối từ migrations/archive/20260901_add_ghostwriting_authorship.sql.
create function public.initiate_author_name_agreement(
  p_order_id uuid, p_actor_id uuid, p_choice text,
  p_ghostwriter_sample_visible boolean default false,
  p_customer_profile_visible boolean default false
) returns public.author_name_agreements as $$
declare
  v_order public.orders;
  v_book public.books;
  v_ghostwriter_name text;
  v_customer_name text;
  v_book_title text;
  v_statement text;
  v_row public.author_name_agreements;
begin
  if p_choice not in ('customer_name', 'co_authorship') then
    raise exception 'Invalid author_display choice: %', p_choice;
  end if;

  select * into v_order from public.orders where id = p_order_id;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.seller_id <> p_actor_id and v_order.buyer_id <> p_actor_id then
    raise exception 'Only order parties can start an author-name agreement';
  end if;
  if v_order.book_id is null then raise exception 'Order has no attached manuscript'; end if;
  if exists (select 1 from public.author_name_agreements where order_id = p_order_id) then
    raise exception 'An author-name agreement already exists for this order';
  end if;

  select * into v_book from public.books where id = v_order.book_id;
  select nickname into v_ghostwriter_name from public.profiles where id = v_order.seller_id;
  select nickname into v_customer_name from public.profiles where id = v_order.buyer_id;
  v_book_title := v_book.title;

  insert into public.author_name_agreements (
    order_id, book_id, ghostwriter_id, customer_id, author_display_choice,
    ghostwriter_sample_visible, customer_profile_visible
  ) values (
    p_order_id, v_order.book_id, v_order.seller_id, v_order.buyer_id, p_choice,
    p_ghostwriter_sample_visible, p_customer_profile_visible
  ) returning * into v_row;

  -- Bên khởi tạo tự xác nhận phần của mình ngay — statement SINH RIÊNG
  -- theo đúng vai trò (chủ ngữ là chính người xác nhận), y hệt logic ở
  -- confirm_author_name_agreement() bên dưới — không suy ra bằng cách
  -- thay thế chuỗi (dễ sai nếu 2 tên trùng/lồng nhau).
  if p_actor_id = v_order.seller_id then
    v_statement := case p_choice
      when 'customer_name' then format('Tôi, %s, đồng ý để %s đứng tên tác giả công khai đối với tác phẩm "%s".', v_ghostwriter_name, v_customer_name, v_book_title)
      else format('Tôi, %s, đồng ý cùng %s đứng tên đồng tác giả công khai đối với tác phẩm "%s".', v_ghostwriter_name, v_customer_name, v_book_title)
    end;
    update public.author_name_agreements
      set ghostwriter_confirmed_at = now(), ghostwriter_statement_text = v_statement
      where id = v_row.id returning * into v_row;
  else
    v_statement := case p_choice
      when 'customer_name' then format('Tôi, %s, đồng ý đứng tên tác giả công khai đối với tác phẩm "%s" do %s viết hộ.', v_customer_name, v_book_title, v_ghostwriter_name)
      else format('Tôi, %s, đồng ý cùng %s đứng tên đồng tác giả công khai đối với tác phẩm "%s".', v_customer_name, v_ghostwriter_name, v_book_title)
    end;
    update public.author_name_agreements
      set customer_confirmed_at = now(), customer_statement_text = v_statement
      where id = v_row.id returning * into v_row;
  end if;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'author_name_agreement_initiated', p_actor_id, jsonb_build_object('choice', p_choice));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.initiate_author_name_agreement from public, anon, authenticated;
grant execute on function public.initiate_author_name_agreement to service_role;

-- confirm_author_name_agreement(): bản cuối từ migrations/archive/20260901_add_ghostwriting_authorship.sql.
create function public.confirm_author_name_agreement(p_agreement_id uuid, p_actor_id uuid)
returns public.author_name_agreements as $$
declare
  v_row public.author_name_agreements;
  v_order public.orders;
  v_ghostwriter_name text;
  v_customer_name text;
  v_book_title text;
  v_statement text;
begin
  select * into v_row from public.author_name_agreements where id = p_agreement_id for update;
  if v_row is null then raise exception 'Agreement % not found', p_agreement_id; end if;
  if v_row.ghostwriter_confirmed_at is not null and v_row.customer_confirmed_at is not null then
    raise exception 'Agreement already fully confirmed — immutable';
  end if;

  select nickname into v_ghostwriter_name from public.profiles where id = v_row.ghostwriter_id;
  select nickname into v_customer_name from public.profiles where id = v_row.customer_id;
  select title into v_book_title from public.books where id = v_row.book_id;

  if p_actor_id = v_row.ghostwriter_id and v_row.ghostwriter_confirmed_at is null then
    v_statement := case v_row.author_display_choice
      when 'customer_name' then format('Tôi, %s, đồng ý để %s đứng tên tác giả công khai đối với tác phẩm "%s".', v_ghostwriter_name, v_customer_name, v_book_title)
      else format('Tôi, %s, đồng ý cùng %s đứng tên đồng tác giả công khai đối với tác phẩm "%s".', v_ghostwriter_name, v_customer_name, v_book_title)
    end;
    update public.author_name_agreements
      set ghostwriter_confirmed_at = now(), ghostwriter_statement_text = v_statement
      where id = p_agreement_id returning * into v_row;
  elsif p_actor_id = v_row.customer_id and v_row.customer_confirmed_at is null then
    v_statement := case v_row.author_display_choice
      when 'customer_name' then format('Tôi, %s, đồng ý đứng tên tác giả công khai đối với tác phẩm "%s" do %s viết hộ.', v_customer_name, v_book_title, v_ghostwriter_name)
      else format('Tôi, %s, đồng ý cùng %s đứng tên đồng tác giả công khai đối với tác phẩm "%s".', v_customer_name, v_ghostwriter_name, v_book_title)
    end;
    update public.author_name_agreements
      set customer_confirmed_at = now(), customer_statement_text = v_statement
      where id = p_agreement_id returning * into v_row;
  else
    raise exception 'Actor % has no pending confirmation on this agreement', p_actor_id;
  end if;

  select * into v_order from public.orders where id = v_row.order_id;
  insert into public.order_events (order_id, event_type, actor_id)
  values (v_row.order_id, 'author_name_agreement_confirmed', p_actor_id);

  if v_row.ghostwriter_confirmed_at is not null and v_row.customer_confirmed_at is not null then
    update public.books set author_display = v_row.author_display_choice where id = v_row.book_id;
    insert into public.order_events (order_id, event_type, actor_id, payload)
    values (v_row.order_id, 'author_name_agreement_finalized', null, jsonb_build_object('choice', v_row.author_display_choice));
  end if;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.confirm_author_name_agreement from public, anon, authenticated;
grant execute on function public.confirm_author_name_agreement to service_role;

-- --- 12i. Độ uy tín + tranh chấp ---

-- recalculate_trust_score(): bản cuối từ migrations/archive/20260901_add_trust_and_disputes.sql.
create function public.recalculate_trust_score(p_user_id uuid)
returns public.profiles as $$
declare
  v_completed integer;
  v_cancelled_at_fault integer;
  v_off_platform integer;
  v_violations integer;
  v_row public.profiles;
begin
  select count(*) into v_completed
    from public.orders
    where status = 'completed' and (buyer_id = p_user_id or seller_id = p_user_id);

  -- "Lỗi của user này" = user đó là bên đã YÊU CẦU hủy (cancelled_by đúng
  -- vai trò của họ trong order) và bên kia đã đồng ý — tự nhận trách
  -- nhiệm hủy giữa chừng, không phải bên bị hủy oan.
  select count(*) into v_cancelled_at_fault
    from public.order_cancel_requests r
    join public.orders o on o.id = r.order_id
    where r.status = 'agreed'
      and (
        (r.cancelled_by = 'buyer' and o.buyer_id = p_user_id)
        or (r.cancelled_by = 'seller' and o.seller_id = p_user_id)
      );

  select count(*) into v_off_platform
    from public.direct_messages
    where sender_id = p_user_id and flagged_off_platform = true;

  select count(*) into v_violations
    from public.disputes
    where at_fault_user_id = p_user_id and status = 'resolved';

  update public.profiles
    set trust_orders_completed = v_completed,
        trust_orders_cancelled_at_fault = v_cancelled_at_fault,
        trust_off_platform_flags = v_off_platform,
        trust_violations_resolved = v_violations
    where id = p_user_id
    returning * into v_row;

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.recalculate_trust_score from public, anon, authenticated;
grant execute on function public.recalculate_trust_score to service_role;

-- open_dispute(): bản cuối từ migrations/archive/20260901_add_trust_and_disputes.sql.
create function public.open_dispute(
  p_order_id uuid, p_reporter_id uuid, p_reason_category text, p_description text
) returns public.disputes as $$
declare
  v_order public.orders;
  v_events jsonb;
  v_grants jsonb;
  v_agreement jsonb;
  v_messages jsonb;
  v_row public.disputes;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if v_order is null then raise exception 'Order % not found', p_order_id; end if;
  if v_order.buyer_id <> p_reporter_id and v_order.seller_id <> p_reporter_id then
    raise exception 'Only order parties can open a dispute';
  end if;
  if v_order.status in ('completed', 'cancelled', 'disputed') then
    raise exception 'Cannot open a dispute on this order in status %', v_order.status;
  end if;

  select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at), '[]'::jsonb) into v_events
    from public.order_events e where e.order_id = p_order_id;

  select coalesce(jsonb_agg(to_jsonb(g) order by g.granted_at), '[]'::jsonb) into v_grants
    from public.manuscript_access_grants g where g.book_id = v_order.book_id;

  select to_jsonb(a) into v_agreement from public.author_name_agreements a where a.order_id = p_order_id;

  select coalesce(jsonb_agg(to_jsonb(m) order by m.created_at), '[]'::jsonb) into v_messages
    from public.direct_messages m
    where (m.sender_id = v_order.buyer_id and m.recipient_id = v_order.seller_id)
       or (m.sender_id = v_order.seller_id and m.recipient_id = v_order.buyer_id);

  insert into public.disputes (order_id, reporter_id, reason_category, description, evidence_snapshot)
  values (
    p_order_id, p_reporter_id, p_reason_category, p_description,
    jsonb_build_object('order_events', v_events, 'manuscript_access_grants', v_grants, 'author_name_agreement', v_agreement, 'messages', v_messages, 'snapshot_at', now())
  ) returning * into v_row;

  update public.orders set status = 'disputed' where id = p_order_id;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (p_order_id, 'dispute_opened', p_reporter_id, jsonb_build_object('dispute_id', v_row.id, 'reason_category', p_reason_category));

  return v_row;
end;
$$ language plpgsql security definer;

revoke execute on function public.open_dispute from public, anon, authenticated;
grant execute on function public.open_dispute to service_role;

-- resolve_dispute(): bản cuối từ migrations/archive/20260901_add_trust_and_disputes.sql.
create function public.resolve_dispute(
  p_dispute_id uuid, p_admin_id uuid, p_resolution_note text,
  p_at_fault_user_id uuid default null, p_resume_status public.order_status default 'cancelled',
  p_refund_amount integer default 0
) returns public.disputes as $$
declare
  v_dispute public.disputes;
  v_order public.orders;
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Only admins can resolve a dispute';
  end if;
  if p_resume_status = 'disputed' then raise exception 'p_resume_status cannot be disputed'; end if;

  select * into v_dispute from public.disputes where id = p_dispute_id for update;
  if v_dispute is null or v_dispute.status <> 'open' then
    raise exception 'Dispute % not found or already resolved', p_dispute_id;
  end if;

  select * into v_order from public.orders where id = v_dispute.order_id for update;

  if p_refund_amount > 0 then
    perform public.apply_transaction(
      p_user_id => v_order.buyer_id, p_type => 'order_refund', p_amount => p_refund_amount,
      p_reference_type => 'order', p_reference_id => v_order.id
    );
  end if;

  update public.orders set status = p_resume_status,
    cancelled_at = case when p_resume_status = 'cancelled' then now() else cancelled_at end
    where id = v_order.id;

  update public.disputes
    set status = 'resolved', resolution_note = p_resolution_note, at_fault_user_id = p_at_fault_user_id,
        resolved_by = p_admin_id, resolved_at = now()
    where id = p_dispute_id
    returning * into v_dispute;

  insert into public.order_events (order_id, event_type, actor_id, payload)
  values (
    v_order.id, 'dispute_resolved', p_admin_id,
    jsonb_build_object('resolution_note', p_resolution_note, 'at_fault_user_id', p_at_fault_user_id, 'refund_amount', p_refund_amount)
  );

  if p_at_fault_user_id is not null then
    perform public.recalculate_trust_score(p_at_fault_user_id);
  end if;

  return v_dispute;
end;
$$ language plpgsql security definer;

revoke execute on function public.resolve_dispute from public, anon, authenticated;
grant execute on function public.resolve_dispute to service_role;

create index if not exists orders_listing_status_idx
  on public.orders (listing_id, status);
create index if not exists author_name_agreements_ghostwriter_idx
  on public.author_name_agreements (ghostwriter_id);
create index if not exists author_name_agreements_customer_idx
  on public.author_name_agreements (customer_id);

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/10_legal_agreements.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 10 — Văn bản pháp lý  (10_legal_agreements.sql)
-- =======================================================================
-- Phạm vi: agreement_acceptances — lần xác nhận gần nhất mỗi văn bản (tab
-- "Cam kết & Thỏa thuận").
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     agreement_acceptances
--
-- Gộp từ migration (migrations/archive/):
--   20260828_add_agreement_acceptances.sql
--
-- Phụ thuộc (phải chạy trước): không có
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- migrations/archive/20260828_add_agreement_acceptances.sql — 1 dòng/(user, văn
-- bản) giữ lần xác nhận GẦN NHẤT cho tab "Cam kết & Thỏa thuận" (/ca-nhan).
-- agreement_id tham chiếu AgreementId trong src/lib/legal/registry.ts,
-- không có bảng "agreements" riêng — danh sách văn bản là hằng số trong
-- code. accepted_version = "UTD" (yyyy-MM-dd) của văn bản lúc xác nhận; khi
-- văn bản được cập nhật (updatedAt đổi), version cũ không còn khớp nữa và
-- ứng dụng tự coi là "Chưa xác nhận" — không cần cột trạng thái riêng.
create table public.agreement_acceptances (
  user_id uuid not null references auth.users (id) on delete cascade,
  agreement_id text not null check (char_length(agreement_id) between 1 and 64),
  accepted_at timestamptz not null default now(),
  accepted_version text not null,
  primary key (user_id, agreement_id)
);

alter table public.agreement_acceptances enable row level security;

create policy "users manage their own agreement acceptances"
  on public.agreement_acceptances for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/11_contests.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 11 — Cuộc thi (Contest Engine)  (11_contests.sql)
-- =======================================================================
-- Phạm vi: contests/submissions/votes/awards, trigger chặn trên
-- books/chapters, RPC, xếp hạng + feed, cờ cần bổ sung, snapshot, chi trả
-- giải, tín hiệu + gian lận, điểm, chấm giám khảo, chấm chung cuộc + công
-- bố, nhiệm vụ sự kiện, Contest Passport, chụp hạng BXH.
--
-- Đối tượng tạo trong file này:
--   Bảng:
--     contests, contest_status_events, contest_submissions,
--     contest_submission_events, contest_votes, contest_awards,
--     contest_reminders, contest_submission_snapshots,
--     contest_submission_snapshot_chapters, contest_fraud_signals,
--     contest_submission_scores, contest_score_state,
--     contest_scoring_configs, contest_judges, contest_judge_scorecards,
--     contest_judge_criterion_scores, contest_judge_score_events,
--     contest_score_runs, contest_score_snapshots, contest_passport_reads,
--     contest_passports, contest_rank_snapshots
--   View:
--     contest_award_details
--   Hàm:
--     contest_word_count, contest_status_transition_allowed,
--     contest_submission_transition_allowed, contest_config_missing_key,
--     contests_guard_write, contests_prevent_delete,
--     contest_submissions_guard_write, get_books_contest_stats,
--     book_has_active_contest_entry,
--     book_has_active_exclusive_contest_entry,
--     chapters_block_paid_during_contest,
--     books_block_exclusive_off_during_contest, transition_contest_status,
--     submit_contest_entry, set_contest_submission_status,
--     cast_contest_vote, retract_contest_vote, get_contest_ranking,
--     get_contest_entries, get_contest_summaries, add_contest_review_flag,
--     resolve_contest_review_flag, contest_book_needs_snapshot,
--     take_contest_snapshots_for_book, chapters_snapshot_before_write,
--     books_snapshot_before_write, snapshot_contest_submissions,
--     purge_contest_snapshots, pay_contest_award, refresh_contest_scores,
--     get_contest_score_ranking, get_contest_signal_feed,
--     get_contest_hidden_gem_pools, detect_contest_fraud_signals,
--     review_contest_fraud_signal, get_contest_entry_stats,
--     force_server_created_at, force_server_added_at,
--     contests_guard_scoring_window, contest_scoring_configs_immutable,
--     set_contest_scoring_config, save_judge_scorecard,
--     review_judge_scorecard, get_contest_scoring_metrics,
--     contest_score_snapshots_immutable, save_contest_score_run,
--     contest_score_runs_guard_update, publish_contest_score_run,
--     contest_quest_available, add_event_quest_slot, reset_event_quest_slot,
--     record_contest_activity, contest_passport_state,
--     snapshot_contest_ranks
--   Kiểu (enum):
--     contest_status, contest_submission_status
--   Thêm cột vào bảng của file trước:
--     task_templates.{quest_pool, contest_action},
--     user_quest_pool.{slot_kind, contest_id, reroll_count}
--
-- Gộp từ migration (migrations/archive/):
--   20260926_add_contest_award_payout.sql,
--   20260926_add_contest_engine_core.sql,
--   20260926_add_contest_entry_stats.sql,
--   20260926_add_contest_fraud_detection.sql,
--   20260926_add_contest_judging.sql,
--   20260926_add_contest_ranking_and_feeds.sql,
--   20260926_add_contest_review_flags.sql, 20260926_add_contest_scores.sql,
--   20260926_add_contest_signal_feeds.sql,
--   20260926_add_contest_snapshots.sql, 20260926_add_final_scoring.sql,
--   20260926_add_score_run_publish.sql, 20260926_add_scoring_tracking.sql,
--   20260927_add_contest_passport.sql, 20260927_add_contest_quests.sql,
--   20260928_add_contest_rank_snapshots.sql,
--   20260928_contest_dry_run_fixes.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql, 03_reading.sql, 04_wallet_and_payments.sql,
--   05_quests_and_achievements.sql, 06_social_and_messaging.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- --- Contest Engine — lõi Phase 1 (cuộc thi viết). Contest ─< contest_submissions
-- >─ Book (n–n); books vẫn là nguồn chân lý, không thêm cột nào vào books/
-- chapters. Mọi ghi qua service-role + RPC; client không có quyền ghi bảng
-- contest. Hai trigger mới trên bảng có sẵn: chapters_block_paid_during_contest
-- (D8) và books_block_exclusive_off_during_contest (D11). Thiết kế:
-- docs/CONTEST_ENGINE_AUDIT_AND_PLAN.md. Xem
-- migrations/archive/20260926_add_contest_engine_core.sql. ---

-- ---------------------------------------------------------------------
-- 1. Enums
-- ---------------------------------------------------------------------
do $$ begin
  create type public.contest_status as enum (
    'draft', 'announced', 'submission_open', 'submission_closed',
    'community_voting', 'judging', 'results', 'archived'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.contest_submission_status as enum (
    'submitted', 'eligible', 'ineligible', 'withdrawn', 'disqualified', 'shortlisted'
  );
exception when duplicate_object then null; end $$;

-- ---------------------------------------------------------------------
-- 2. Hàm thuần (không phụ thuộc bảng contest)
-- ---------------------------------------------------------------------

-- Cùng định nghĩa với countWords() ở src/lib/authoring/split-chapters.ts
-- (/\S+/g). JS coi NBSP và các khoảng trắng Unicode là khoảng trắng, còn
-- [:space:] của Postgres thì không → đổi chúng thành dấu cách trước khi đếm.
create or replace function public.contest_word_count(p text)
returns integer
language sql
immutable
parallel safe
as $$
  select count(*)::integer
  from regexp_matches(
    regexp_replace(coalesce(p, ''), '[\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]', ' ', 'g'),
    '\S+', 'g'
  );
$$;

-- Ma trận chuyển trạng thái cuộc thi (mục VI.1): chỉ đi tiến.
create or replace function public.contest_status_transition_allowed(
  p_from public.contest_status, p_to public.contest_status
) returns boolean
language sql
immutable
as $$
  select (p_from, p_to) in (
    ('draft'::public.contest_status, 'announced'::public.contest_status),
    ('announced', 'submission_open'),
    ('submission_open', 'submission_closed'),
    ('submission_closed', 'community_voting'),
    ('submission_closed', 'judging'),
    ('submission_closed', 'results'),
    ('community_voting', 'judging'),
    ('community_voting', 'results'),
    ('judging', 'results'),
    ('results', 'archived')
  );
$$;

-- Ma trận chuyển trạng thái bài dự thi (mục IV.4) — phần không phụ thuộc
-- người thực hiện. Ai được làm gì kiểm ở set_contest_submission_status().
create or replace function public.contest_submission_transition_allowed(
  p_from public.contest_submission_status, p_to public.contest_submission_status
) returns boolean
language sql
immutable
as $$
  select (p_from, p_to) in (
    ('submitted'::public.contest_submission_status, 'eligible'::public.contest_submission_status),
    ('submitted', 'ineligible'),
    ('submitted', 'withdrawn'),
    ('submitted', 'disqualified'),
    ('eligible', 'ineligible'),
    ('eligible', 'withdrawn'),
    ('eligible', 'shortlisted'),
    ('eligible', 'disqualified'),
    ('ineligible', 'eligible'),
    ('ineligible', 'disqualified'),
    ('withdrawn', 'eligible'),      -- nộp lại, chỉ qua submit_contest_entry()
    ('shortlisted', 'disqualified')
  );
$$;

-- Trả tên khoá thiếu/sai kiểu đầu tiên, hoặc null nếu cấu hình đủ.
create or replace function public.contest_config_missing_key(
  p_eligibility jsonb, p_vote jsonb
) returns text
language sql
immutable
as $$
  select case
    when jsonb_typeof(p_eligibility -> 'allow_resubmit_after_withdraw') is distinct from 'boolean'
      then 'eligibility_rules.allow_resubmit_after_withdraw'
    when jsonb_typeof(p_eligibility -> 'require_exclusive') is distinct from 'boolean'
      then 'eligibility_rules.require_exclusive'
    when jsonb_typeof(p_eligibility -> 'allow_multi_contest') is distinct from 'boolean'
      then 'eligibility_rules.allow_multi_contest'
    when coalesce(jsonb_typeof(p_eligibility -> 'max_entries_per_author'), 'missing') not in ('number', 'null')
      then 'eligibility_rules.max_entries_per_author'
    when jsonb_typeof(p_vote -> 'min_account_age_days') is distinct from 'number'
      then 'vote_rules.min_account_age_days'
    when jsonb_typeof(p_vote -> 'require_completed_chapter') is distinct from 'boolean'
      then 'vote_rules.require_completed_chapter'
    else null
  end;
$$;

-- ---------------------------------------------------------------------
-- 3. contests
-- ---------------------------------------------------------------------
create table if not exists public.contests (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  title text not null,
  short_description text not null default '',
  description text not null default '',
  key_visual_url text,
  banner_url text,
  status public.contest_status not null default 'draft',
  is_featured boolean not null default false,

  submission_start timestamptz not null,
  submission_end timestamptz not null,
  voting_start timestamptz,
  voting_end timestamptz,
  judging_start timestamptz,
  judging_end timestamptz,
  result_at timestamptz,
  results_published_at timestamptz,   -- null = kết quả chưa công bố

  rules_content text not null default '',
  rules_version text not null default '1',   -- Q5: khoá cùng thể lệ khi rời draft
  prizes_summary jsonb not null default '[]'::jsonb,
  eligibility_rules jsonb not null default '{}'::jsonb,
  vote_rules jsonb not null default '{}'::jsonb,
  scoring_config jsonb not null default '{}'::jsonb,
  legacy_stats jsonb,                  -- thống kê mùa thi, chụp khi chuyển 'archived' (XIX.2)

  created_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz,

  constraint contests_submission_window check (submission_start < submission_end),
  constraint contests_voting_window check (
    voting_start is null or voting_end is null or voting_start < voting_end),
  constraint contests_voting_after_open check (
    voting_start is null or voting_start >= submission_start),
  constraint contests_judging_window check (
    judging_start is null or judging_end is null or judging_start < judging_end),
  constraint contests_config_objects check (
    jsonb_typeof(eligibility_rules) = 'object' and jsonb_typeof(vote_rules) = 'object'
    and jsonb_typeof(scoring_config) = 'object' and jsonb_typeof(prizes_summary) = 'array')
);

create index if not exists contests_status_idx
  on public.contests (status, submission_end);
create index if not exists contests_featured_idx
  on public.contests (is_featured) where is_featured;

-- Nhật ký chuyển trạng thái (actor null = cron hệ thống).
create table if not exists public.contest_status_events (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null references public.contests (id) on delete cascade,
  from_status public.contest_status,
  to_status public.contest_status not null,
  actor_id uuid references auth.users (id),
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists contest_status_events_contest_idx
  on public.contest_status_events (contest_id, created_at);

-- Chèn: luôn bắt đầu ở 'draft'.
-- Sửa: kiểm ma trận trạng thái, cấu hình đủ khoá khi rời draft, khung bình
-- chọn khi vào community_voting; khoá thể lệ/slug sau draft (Q5), khoá
-- scoring_config từ lúc mở bình chọn; tự cập nhật updated_at.
create or replace function public.contests_guard_write()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_missing text;
begin
  if tg_op = 'INSERT' then
    if new.status <> 'draft' then
      raise exception 'A new contest must start as draft' using hint = 'contest_must_start_draft';
    end if;
    return new;
  end if;

  if new.status is distinct from old.status then
    if not public.contest_status_transition_allowed(old.status, new.status) then
      raise exception 'Contest status cannot go from % to %', old.status, new.status
        using hint = 'invalid_status_transition';
    end if;
    if old.status = 'draft' then
      v_missing := public.contest_config_missing_key(new.eligibility_rules, new.vote_rules);
      if v_missing is not null then
        raise exception 'Contest config is incomplete: %', v_missing using hint = 'config_incomplete';
      end if;
    end if;
    if new.status = 'community_voting' and (new.voting_start is null or new.voting_end is null) then
      raise exception 'Voting window must be set before community voting' using hint = 'voting_window_missing';
    end if;
  end if;

  if old.status <> 'draft' and (
       new.slug is distinct from old.slug
    or new.eligibility_rules is distinct from old.eligibility_rules
    or new.vote_rules is distinct from old.vote_rules
    or new.prizes_summary is distinct from old.prizes_summary
  ) then
    raise exception 'Contest rules are locked once the contest is public' using hint = 'rules_locked';
  end if;

  -- Rule text may change while announced, strictly before the original opening time.
  -- Checking both rows prevents changing the deadline to unlock an already-started contest.
  if (new.rules_content is distinct from old.rules_content
      or new.rules_version is distinct from old.rules_version)
     and old.status <> 'draft'
     and not (old.status = 'announced' and new.status = 'announced'
              and now() < old.submission_start and now() < new.submission_start) then
    raise exception 'Contest rules are locked once the contest has started' using hint = 'rules_locked';
  end if;

  if new.scoring_config is distinct from old.scoring_config and (
       old.status in ('community_voting', 'judging', 'results', 'archived')
    or (old.voting_start is not null and now() >= old.voting_start)
  ) then
    raise exception 'Scoring formula is locked once voting has opened' using hint = 'scoring_locked';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists contests_guard_write on public.contests;
create trigger contests_guard_write
  before insert or update on public.contests
  for each row execute function public.contests_guard_write();

-- Cuộc thi đã công khai không bao giờ bị hard-delete (X).
create or replace function public.contests_prevent_delete()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.status <> 'draft' then
    raise exception 'Only draft contests can be deleted' using hint = 'contest_not_deletable';
  end if;
  return old;
end;
$$;

drop trigger if exists contests_prevent_delete on public.contests;
create trigger contests_prevent_delete
  before delete on public.contests
  for each row execute function public.contests_prevent_delete();

-- ---------------------------------------------------------------------
-- 4. contest_submissions
-- ---------------------------------------------------------------------
create table if not exists public.contest_submissions (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null references public.contests (id) on delete restrict,
  book_id uuid not null references public.books (id) on delete restrict,
  author_id uuid not null references auth.users (id) on delete restrict,  -- trigger ghi từ books
  -- D2: đạt điều kiện → 'eligible' ngay khi nộp. 'submitted' dành cho duyệt tay sau này.
  status public.contest_submission_status not null default 'eligible',
  status_reason text,                 -- lý do ineligible/disqualified hiển thị cho tác giả
  -- D4 + Q2 ("Cần bổ sung"): mảng cờ, cấu trúc ở XIX.6 của tài liệu thiết kế.
  -- Không tự đổi status. "Cần bổ sung" = còn cờ visible_to_author chưa resolved_at.
  review_flags jsonb not null default '[]'::jsonb,
  status_changed_by uuid references auth.users (id),
  status_changed_at timestamptz not null default now(),
  submitted_at timestamptz not null default now(),   -- đặt lại khi nộp lại sau khi rút
  rules_version_accepted text not null,
  rules_accepted_at timestamptz not null,
  eligibility_result jsonb not null default '[]'::jsonb,  -- kết quả engine lúc nộp, làm bằng chứng
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint contest_submissions_contest_book_key unique (contest_id, book_id),
  constraint contest_submissions_id_contest_key unique (id, contest_id),  -- đích FK tổng hợp
  constraint contest_submissions_json_arrays check (
    jsonb_typeof(review_flags) = 'array' and jsonb_typeof(eligibility_result) = 'array')
);

create index if not exists contest_submissions_contest_status_idx
  on public.contest_submissions (contest_id, status, submitted_at desc, id);
create index if not exists contest_submissions_book_idx on public.contest_submissions (book_id);
create index if not exists contest_submissions_author_idx on public.contest_submissions (author_id);
create index if not exists contest_submissions_flagged_idx
  on public.contest_submissions (contest_id) where review_flags <> '[]'::jsonb;

-- author_id luôn lấy từ books, không bao giờ từ input; kiểm ma trận trạng
-- thái cho mọi đường ghi; tự cập nhật updated_at.
create or replace function public.contest_submissions_guard_write()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  select b.author_id into new.author_id from public.books b where b.id = new.book_id;
  if new.author_id is null then
    raise exception 'Book % not found', new.book_id using hint = 'book_not_found';
  end if;

  if tg_op = 'INSERT' then
    if new.status not in ('submitted', 'eligible') then
      raise exception 'A new submission must be submitted or eligible' using hint = 'invalid_status_transition';
    end if;
  else
    if new.contest_id is distinct from old.contest_id or new.book_id is distinct from old.book_id then
      raise exception 'Submission contest/book cannot change' using hint = 'submission_immutable';
    end if;
    if new.status is distinct from old.status
       and not public.contest_submission_transition_allowed(old.status, new.status) then
      raise exception 'Submission status cannot go from % to %', old.status, new.status
        using hint = 'invalid_status_transition';
    end if;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists contest_submissions_guard_write on public.contest_submissions;
create trigger contest_submissions_guard_write
  before insert or update on public.contest_submissions
  for each row execute function public.contest_submissions_guard_write();

-- Nhật ký chuyển trạng thái bài dự thi (giống book_moderation_actions).
create table if not exists public.contest_submission_events (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references public.contest_submissions (id) on delete cascade,
  from_status public.contest_submission_status,
  to_status public.contest_submission_status not null,
  actor_id uuid references auth.users (id),
  actor_kind text not null check (actor_kind in ('author', 'admin', 'system')),
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists contest_submission_events_submission_idx
  on public.contest_submission_events (submission_id, created_at);

-- ---------------------------------------------------------------------
-- 5. contest_votes, contest_awards, contest_reminders
-- ---------------------------------------------------------------------
create table if not exists public.contest_votes (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null,
  submission_id uuid not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  -- FK tổng hợp: contest_id của vote không thể lệch với contest của bài.
  constraint contest_votes_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete restrict,
  constraint contest_votes_submission_user_key unique (submission_id, user_id)
);

create index if not exists contest_votes_contest_user_idx on public.contest_votes (contest_id, user_id);
create index if not exists contest_votes_submission_created_idx
  on public.contest_votes (submission_id, created_at);

-- Provenance: award -> submission (FK tổng hợp với contest) -> book -> author.
-- Không lưu lặp book_id/author_id; view contest_award_details join sẵn.
create table if not exists public.contest_awards (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null,
  submission_id uuid not null,
  award_code text not null check (award_code ~ '^[a-z0-9_]+$'),  -- 'first_prize', 'readers_choice'
  award_name text not null,
  award_rank integer check (award_rank is null or award_rank > 0),
  category text,
  -- D10: công bố bằng VND, quy đổi sang token; lưu tỷ giá lúc trao vì
  -- TOKEN_TO_VND_RATE (src/lib/wallet/config.ts) còn là giá trị tạm.
  prize_vnd bigint not null default 0 check (prize_vnd >= 0),
  token_vnd_rate integer check (token_vnd_rate is null or token_vnd_rate > 0),
  prize_tokens integer not null default 0 check (prize_tokens >= 0),
  prize_extras text,                  -- quà kèm không quy đổi: hợp đồng xuất bản, banner…
  -- Q6: admin chi thủ công qua pay_contest_award() → grant_platform_bonus() (Slice 1.7).
  payout_transaction_id uuid,
  paid_at timestamptz,
  -- Truyện bị gỡ/loại sau khi có giải → giữ award, nhãn "Đã thu hồi".
  revoked_at timestamptz,
  revoked_by uuid references auth.users (id),
  revoked_reason text,
  badge_icon_url text,
  created_by uuid not null references auth.users (id),
  created_at timestamptz not null default now(),
  constraint contest_awards_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete restrict,
  constraint contest_awards_unique unique (contest_id, award_code, submission_id),
  constraint contest_awards_paid_consistent check ((payout_transaction_id is null) = (paid_at is null)),
  constraint contest_awards_revoked_reason check (revoked_at is null or coalesce(btrim(revoked_reason), '') <> '')
);

create index if not exists contest_awards_submission_idx on public.contest_awards (submission_id);

-- Q4: "Nhắc tôi khi mở" — gửi qua notifications khi cuộc thi sang submission_open.
create table if not exists public.contest_reminders (
  contest_id uuid not null references public.contests (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  notified_at timestamptz,
  primary key (contest_id, user_id)
);

create index if not exists contest_reminders_pending_idx
  on public.contest_reminders (contest_id) where notified_at is null;

-- ---------------------------------------------------------------------
-- 6. Thống kê sách cho eligibility (tính trong DB, không kéo content về Node)
-- ---------------------------------------------------------------------
-- Nhận mảng book id để engine nạp context theo lô (không N+1).
create or replace function public.get_books_contest_stats(p_book_ids uuid[])
returns table (
  book_id uuid,
  published_chapter_count integer,
  total_words integer,
  priced_chapter_count integer
)
language sql
stable
security definer
set search_path = public
as $$
  select b.id,
         (count(c.id) filter (where c.published and c.removed_at is null))::integer,
         coalesce(sum(public.contest_word_count(c.content)) filter (where c.published and c.removed_at is null), 0)::integer,
         (count(c.id) filter (where c.removed_at is null and (c.price > 0 or c.audio_price > 0)))::integer
  from unnest(p_book_ids) as b(id)
  left join public.chapters c on c.book_id = b.id
  group by b.id;
$$;

revoke execute on function public.get_books_contest_stats(uuid[]) from public, anon, authenticated;
grant execute on function public.get_books_contest_stats(uuid[]) to service_role;

-- ---------------------------------------------------------------------
-- 7. D8 + D11 — trigger trên bảng có sẵn
-- ---------------------------------------------------------------------
-- "Đang dự thi" = bài submitted/eligible/shortlisted và cuộc thi chưa sang
-- results/archived. Hết hạn chế tự động — không cần job gỡ khoá.
-- plpgsql (volatile) chứ không phải sql stable: mỗi lần gọi lấy snapshot mới,
-- nên UPDATE đang chờ khoá dòng của submit_contest_entry() sẽ thấy bài vừa commit.
create or replace function public.book_has_active_contest_entry(p_book_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  return exists (
    select 1 from public.contest_submissions cs
    join public.contests c on c.id = cs.contest_id
    where cs.book_id = p_book_id
      and cs.status in ('submitted', 'eligible', 'shortlisted')
      and c.status not in ('results', 'archived')
  );
end;
$$;

create or replace function public.book_has_active_exclusive_contest_entry(p_book_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  return exists (
    select 1 from public.contest_submissions cs
    join public.contests c on c.id = cs.contest_id
    where cs.book_id = p_book_id
      and cs.status in ('submitted', 'eligible', 'shortlisted')
      and c.status not in ('results', 'archived')
      and (c.eligibility_rules ->> 'require_exclusive')::boolean
  );
end;
$$;

-- authenticated cần EXECUTE vì trigger dưới chạy dưới role của người ghi.
revoke execute on function public.book_has_active_contest_entry(uuid) from public, anon;
grant execute on function public.book_has_active_contest_entry(uuid) to authenticated, service_role;
revoke execute on function public.book_has_active_exclusive_contest_entry(uuid) from public, anon;
grant execute on function public.book_has_active_exclusive_contest_entry(uuid) to authenticated, service_role;

-- D8. Bắt cả removed_at: admin khôi phục một chương có giá trong lúc thi cũng bị chặn.
create or replace function public.chapters_block_paid_during_contest()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (new.price > 0 or new.audio_price > 0)
     and new.removed_at is null
     and public.book_has_active_contest_entry(new.book_id) then
    raise exception 'Chapter of a book in an active contest must be free'
      using errcode = 'check_violation', hint = 'contest_paid_chapter';
  end if;
  return new;
end;
$$;

drop trigger if exists chapters_block_paid_during_contest on public.chapters;
create trigger chapters_block_paid_during_contest
  before insert or update of price, audio_price, book_id, removed_at on public.chapters
  for each row execute function public.chapters_block_paid_during_contest();

-- D11. Cần trigger vì authenticated có GRANT UPDATE (is_exclusive) trên books.
create or replace function public.books_block_exclusive_off_during_contest()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.is_exclusive and not new.is_exclusive
     and public.book_has_active_exclusive_contest_entry(new.id) then
    raise exception 'Book in an exclusive-only contest must stay exclusive'
      using errcode = 'check_violation', hint = 'contest_exclusive_lock';
  end if;
  return new;
end;
$$;

drop trigger if exists books_block_exclusive_off_during_contest on public.books;
create trigger books_block_exclusive_off_during_contest
  before update of is_exclusive on public.books
  for each row execute function public.books_block_exclusive_off_during_contest();

-- ---------------------------------------------------------------------
-- 8. RPC (service_role)
-- ---------------------------------------------------------------------

-- Chuyển trạng thái cuộc thi. p_actor_id null = cron hệ thống; khác null thì
-- phải là admin/super_admin (kiểm lại ở DB vì service-role bỏ qua RLS).
create or replace function public.transition_contest_status(
  p_contest_id uuid,
  p_to public.contest_status,
  p_actor_id uuid,
  p_reason text default null
) returns public.contests
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_from public.contest_status;
begin
  if p_actor_id is not null and not exists (
    select 1 from public.profiles where id = p_actor_id and role in ('admin', 'super_admin')
  ) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;

  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  v_from := v_contest.status;

  update public.contests
     set status = p_to,
         archived_at = case when p_to = 'archived' then coalesce(archived_at, now()) else archived_at end,
         results_published_at = case when p_to = 'results' then coalesce(results_published_at, now()) else results_published_at end
   where id = p_contest_id
  returning * into v_contest;

  insert into public.contest_status_events (contest_id, from_status, to_status, actor_id, reason)
  values (p_contest_id, v_from, p_to, p_actor_id, p_reason);

  return v_contest;
end;
$$;

revoke execute on function public.transition_contest_status(uuid, public.contest_status, uuid, text) from public, anon, authenticated;
grant execute on function public.transition_contest_status(uuid, public.contest_status, uuid, text) to service_role;

-- Nộp bài (và nộp lại sau khi rút). TS đã chạy đủ eligibility engine trước;
-- RPC kiểm lại DƯỚI KHOÁ các bất biến có tranh chấp:
--   - khoá dòng contest → tuần tự hoá mọi lần nộp vào cùng cuộc thi
--     (max_entries_per_author không bị vượt khi nộp song song);
--   - khoá dòng sách + mọi chương → không có UPDATE giá / tắt độc quyền chen
--     vào giữa (D8, D11), và 2 lần nộp cùng sách vào 2 cuộc thi khác nhau
--     được tuần tự hoá (allow_multi_contest kiểm đúng cả 2 chiều).
create or replace function public.submit_contest_entry(
  p_contest_id uuid,
  p_book_id uuid,
  p_user_id uuid,
  p_rules_version text,
  p_eligibility_result jsonb
) returns public.contest_submissions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_book public.books;
  v_existing public.contest_submissions;
  v_result public.contest_submissions;
  v_max integer;
begin
  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.status <> 'submission_open'
     or now() < v_contest.submission_start or now() >= v_contest.submission_end then
    raise exception 'Contest is not accepting submissions' using hint = 'submission_closed';
  end if;
  if p_rules_version is distinct from v_contest.rules_version then
    raise exception 'Accepted rules version does not match' using hint = 'rules_version_mismatch';
  end if;

  select * into v_book from public.books where id = p_book_id for update;
  if not found then
    raise exception 'Book % not found', p_book_id using hint = 'book_not_found';
  end if;
  if v_book.author_id is distinct from p_user_id then
    raise exception 'Book is not owned by caller' using hint = 'not_owner';
  end if;
  if not v_book.published or v_book.deleted_at is not null then
    raise exception 'Book is not visible' using hint = 'book_not_visible';
  end if;

  perform 1 from public.chapters where book_id = p_book_id for update;
  if exists (
    select 1 from public.chapters
    where book_id = p_book_id and removed_at is null and (price > 0 or audio_price > 0)
  ) then
    raise exception 'Every chapter must be free to enter a contest' using hint = 'paid_chapters';
  end if;

  if (v_contest.eligibility_rules ->> 'require_exclusive')::boolean and not v_book.is_exclusive then
    raise exception 'Contest requires an exclusive book' using hint = 'not_exclusive';
  end if;

  if exists (
    select 1 from public.contest_submissions s
    join public.contests oc on oc.id = s.contest_id
    where s.book_id = p_book_id
      and s.contest_id <> p_contest_id
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and oc.status not in ('results', 'archived')
      and (not (v_contest.eligibility_rules ->> 'allow_multi_contest')::boolean
           or not (oc.eligibility_rules ->> 'allow_multi_contest')::boolean)
  ) then
    raise exception 'Book is in another contest that does not allow multiple entries'
      using hint = 'multi_contest_conflict';
  end if;

  if jsonb_typeof(v_contest.eligibility_rules -> 'max_entries_per_author') = 'number' then
    v_max := (v_contest.eligibility_rules ->> 'max_entries_per_author')::integer;
    if (
      select count(*) from public.contest_submissions
      where contest_id = p_contest_id and author_id = p_user_id and book_id <> p_book_id
        and status in ('submitted', 'eligible', 'shortlisted')
    ) >= v_max then
      raise exception 'Author reached the entry limit for this contest' using hint = 'max_entries_reached';
    end if;
  end if;

  select * into v_existing from public.contest_submissions
  where contest_id = p_contest_id and book_id = p_book_id for update;

  if found then
    if v_existing.status = 'withdrawn'
       and (v_contest.eligibility_rules ->> 'allow_resubmit_after_withdraw')::boolean then
      update public.contest_submissions
         set status = 'eligible',
             status_reason = null,
             status_changed_by = p_user_id,
             status_changed_at = now(),
             submitted_at = now(),
             rules_version_accepted = p_rules_version,
             rules_accepted_at = now(),
             eligibility_result = coalesce(p_eligibility_result, '[]'::jsonb)
       where id = v_existing.id
      returning * into v_result;

      insert into public.contest_submission_events (submission_id, from_status, to_status, actor_id, actor_kind, reason)
      values (v_result.id, 'withdrawn', 'eligible', p_user_id, 'author', 'resubmit');
      return v_result;
    end if;
    raise exception 'Book is already entered in this contest'
      using errcode = 'unique_violation', hint = 'already_submitted';
  end if;

  insert into public.contest_submissions (
    contest_id, book_id, author_id, status, status_changed_by,
    rules_version_accepted, rules_accepted_at, eligibility_result
  ) values (
    p_contest_id, p_book_id, p_user_id, 'eligible', p_user_id,
    p_rules_version, now(), coalesce(p_eligibility_result, '[]'::jsonb)
  )
  returning * into v_result;

  insert into public.contest_submission_events (submission_id, from_status, to_status, actor_id, actor_kind, reason)
  values (v_result.id, null, 'eligible', p_user_id, 'author', 'submit');
  return v_result;
end;
$$;

revoke execute on function public.submit_contest_entry(uuid, uuid, uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.submit_contest_entry(uuid, uuid, uuid, text, jsonb) to service_role;

-- Đổi trạng thái bài dự thi — ai được làm gì (IV.4, D6):
--   author: chỉ rút (→ withdrawn) bài của chính mình, từ submitted/eligible,
--           khi cuộc thi còn submission_open và trước submission_end (admin
--           đóng nhận bài sớm → bản chụp đã chốt, không rút được nữa);
--   admin:  mọi chuyển hợp lệ trong ma trận trừ withdrawn; ineligible/
--           disqualified bắt buộc lý do (hiển thị cho tác giả);
--   system: submitted → eligible/ineligible (duyệt tự động).
create or replace function public.set_contest_submission_status(
  p_submission_id uuid,
  p_to public.contest_submission_status,
  p_actor_id uuid,
  p_actor_kind text,
  p_reason text default null
) returns public.contest_submissions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_contest public.contests;
  v_result public.contest_submissions;
begin
  select * into v_sub from public.contest_submissions where id = p_submission_id for update;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  select * into v_contest from public.contests where id = v_sub.contest_id;

  if v_sub.status = p_to then
    raise exception 'Submission is already %', p_to using hint = 'no_change';
  end if;

  if p_actor_kind = 'author' then
    if p_to <> 'withdrawn' then
      raise exception 'Authors can only withdraw' using hint = 'not_allowed';
    end if;
    if v_sub.author_id is distinct from p_actor_id then
      raise exception 'Submission is not owned by caller' using hint = 'not_owner';
    end if;
    if v_sub.status not in ('submitted', 'eligible')
       or v_contest.status <> 'submission_open'
       or now() >= v_contest.submission_end then
      raise exception 'Submission can no longer be withdrawn' using hint = 'withdraw_closed';
    end if;
  elsif p_actor_kind = 'admin' then
    if not exists (
      select 1 from public.profiles where id = p_actor_id and role in ('admin', 'super_admin')
    ) then
      raise exception 'Actor is not an admin' using hint = 'not_admin';
    end if;
    if p_to = 'withdrawn' then
      raise exception 'Only the author can withdraw' using hint = 'not_allowed';
    end if;
    if p_to in ('ineligible', 'disqualified') and coalesce(btrim(p_reason), '') = '' then
      raise exception 'A reason is required' using hint = 'reason_required';
    end if;
  elsif p_actor_kind = 'system' then
    if p_actor_id is not null or v_sub.status <> 'submitted' or p_to not in ('eligible', 'ineligible') then
      raise exception 'System can only review submitted entries' using hint = 'not_allowed';
    end if;
  else
    raise exception 'Unknown actor kind %', p_actor_kind using hint = 'not_allowed';
  end if;

  -- Ma trận (không phụ thuộc người thực hiện) được trigger guard kiểm.
  update public.contest_submissions
     set status = p_to,
         status_reason = case when p_to in ('ineligible', 'disqualified') then btrim(p_reason) else null end,
         status_changed_by = p_actor_id,
         status_changed_at = now()
   where id = p_submission_id
  returning * into v_result;

  insert into public.contest_submission_events (submission_id, from_status, to_status, actor_id, actor_kind, reason)
  values (p_submission_id, v_sub.status, p_to, p_actor_id, p_actor_kind, nullif(btrim(p_reason), ''));

  return v_result;
end;
$$;

revoke execute on function public.set_contest_submission_status(uuid, public.contest_submission_status, uuid, text, text) from public, anon, authenticated;
grant execute on function public.set_contest_submission_status(uuid, public.contest_submission_status, uuid, text, text) to service_role;

-- Bình chọn (D5): 1 phiếu / bài / tài khoản, không giới hạn số bài; đã đọc
-- hết ≥ 1 chương đang hiển thị của truyện (reading_history chỉ có dòng khi
-- tới đoạn cuối chương, qua kiểm quyền đọc ở server); tài khoản đủ tuổi.
create or replace function public.cast_contest_vote(
  p_user_id uuid,
  p_submission_id uuid
) returns public.contest_votes
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_contest public.contests;
  v_user_created timestamptz;
  v_vote public.contest_votes;
begin
  select * into v_sub from public.contest_submissions where id = p_submission_id;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  select * into v_contest from public.contests where id = v_sub.contest_id;

  if v_contest.status not in ('submission_open', 'submission_closed', 'community_voting')
     or v_contest.voting_start is null or v_contest.voting_end is null
     or now() < v_contest.voting_start or now() >= v_contest.voting_end then
    raise exception 'Voting is not open' using hint = 'voting_closed';
  end if;

  if v_sub.status not in ('eligible', 'shortlisted') or not exists (
    select 1 from public.books b where b.id = v_sub.book_id and b.published and b.deleted_at is null
  ) then
    raise exception 'Entry cannot receive votes' using hint = 'entry_not_votable';
  end if;

  if v_sub.author_id = p_user_id then
    raise exception 'Authors cannot vote for their own entry' using hint = 'own_entry';
  end if;

  select created_at into v_user_created from auth.users where id = p_user_id;
  if v_user_created is null then
    raise exception 'User % not found', p_user_id using hint = 'user_not_found';
  end if;
  if v_user_created > now() - make_interval(days => (v_contest.vote_rules ->> 'min_account_age_days')::integer) then
    raise exception 'Account is too new to vote' using hint = 'account_too_new';
  end if;

  if (v_contest.vote_rules ->> 'require_completed_chapter')::boolean and not exists (
    select 1 from public.reading_history rh
    join public.chapters ch on ch.id = rh.chapter_id
    where rh.user_id = p_user_id
      and ch.book_id = v_sub.book_id
      and ch.published and ch.removed_at is null
  ) then
    raise exception 'Read at least one chapter before voting' using hint = 'no_completed_chapter';
  end if;

  insert into public.contest_votes (contest_id, submission_id, user_id)
  values (v_sub.contest_id, p_submission_id, p_user_id)
  on conflict (submission_id, user_id) do nothing
  returning * into v_vote;

  if v_vote.id is null then
    raise exception 'Already voted for this entry' using hint = 'already_voted';
  end if;
  return v_vote;
end;
$$;

revoke execute on function public.cast_contest_vote(uuid, uuid) from public, anon, authenticated;
grant execute on function public.cast_contest_vote(uuid, uuid) to service_role;

-- Bỏ phiếu — chỉ trong khung bình chọn. Trả true nếu có phiếu để bỏ.
create or replace function public.retract_contest_vote(
  p_user_id uuid,
  p_submission_id uuid
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_deleted integer;
begin
  select c.* into v_contest
  from public.contest_submissions s join public.contests c on c.id = s.contest_id
  where s.id = p_submission_id;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;

  if v_contest.status not in ('submission_open', 'submission_closed', 'community_voting')
     or v_contest.voting_start is null or v_contest.voting_end is null
     or now() < v_contest.voting_start or now() >= v_contest.voting_end then
    raise exception 'Voting is not open' using hint = 'voting_closed';
  end if;

  delete from public.contest_votes where submission_id = p_submission_id and user_id = p_user_id;
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

revoke execute on function public.retract_contest_vote(uuid, uuid) from public, anon, authenticated;
grant execute on function public.retract_contest_vote(uuid, uuid) to service_role;

-- ---------------------------------------------------------------------
-- 9. RLS + GRANT
-- ---------------------------------------------------------------------
alter table public.contests enable row level security;
alter table public.contest_status_events enable row level security;
alter table public.contest_submissions enable row level security;
alter table public.contest_submission_events enable row level security;
alter table public.contest_votes enable row level security;
alter table public.contest_awards enable row level security;
alter table public.contest_reminders enable row level security;

-- Không có đường ghi nào cho client: bỏ luôn quyền ghi mặc định của Supabase.
revoke insert, update, delete, truncate on
  public.contests, public.contest_status_events, public.contest_submissions,
  public.contest_submission_events, public.contest_votes, public.contest_awards,
  public.contest_reminders
from anon, authenticated;

-- contests: công khai trừ nháp. Admin đọc nháp qua route service-role (bỏ
-- qua RLS) — KHÔNG hỏi public.profiles ở đây: policy SELECT của profiles tự
-- truy vấn lại profiles, nên mọi policy khác tham chiếu profiles đều gây
-- "infinite recursion detected in policy for relation profiles" (42P17) khi
-- anon/authenticated đọc bảng này.
drop policy if exists "public contests are readable" on public.contests;
create policy "public contests are readable"
  on public.contests for select
  using (status <> 'draft');

-- contest_submissions: công khai chỉ khi bài hợp lệ, cuộc thi không nháp VÀ
-- sách còn hiển thị (tôn trọng moderation); tác giả thấy bài của mình.
-- Archive hiển thị bài của sách đã gỡ qua API service-role (placeholder), không qua policy này.
drop policy if exists "public contest submissions are readable" on public.contest_submissions;
create policy "public contest submissions are readable"
  on public.contest_submissions for select
  using (
    auth.uid() = author_id
    or (
      status in ('eligible', 'shortlisted')
      and exists (select 1 from public.contests c where c.id = contest_id and c.status <> 'draft')
      and exists (select 1 from public.books b where b.id = book_id and b.published and b.deleted_at is null)
    )
  );

-- contest_votes: chỉ thấy phiếu của chính mình (không lộ ai bầu cho ai).
drop policy if exists "users view their own contest votes" on public.contest_votes;
create policy "users view their own contest votes"
  on public.contest_votes for select
  using (auth.uid() = user_id);

-- contest_awards: chỉ công khai khi kết quả đã công bố.
drop policy if exists "published contest awards are readable" on public.contest_awards;
create policy "published contest awards are readable"
  on public.contest_awards for select
  using (exists (
    select 1 from public.contests c
    where c.id = contest_id and c.status in ('results', 'archived')
      and c.results_published_at is not null and c.results_published_at <= now()
  ));

drop policy if exists "users view their own contest reminders" on public.contest_reminders;
create policy "users view their own contest reminders"
  on public.contest_reminders for select
  using (auth.uid() = user_id);

-- contest_status_events / contest_submission_events: không có policy select
-- → chỉ service-role đọc; API trả phần tác giả được xem.

-- security_invoker: view chạy RLS của người gọi → không lộ award chưa công
-- bố (view mặc định chạy quyền OWNER, bỏ qua RLS của contest_awards).
create or replace view public.contest_award_details
  with (security_invoker = true) as
  select a.*, s.book_id, s.author_id, c.slug as contest_slug, c.title as contest_title
  from public.contest_awards a
  join public.contest_submissions s on s.id = a.submission_id
  join public.contests c on c.id = a.contest_id;

revoke insert, update, delete, truncate on public.contest_award_details from anon, authenticated;
grant select on public.contest_award_details to anon, authenticated;

-- --- Contest Engine — xếp hạng + feed (đọc, service_role): BXH Độc giả yêu
-- thích (popular-v1 = số phiếu hợp lệ, rank() toàn cục, keyset), feed
-- new/discover/az có trạng thái bình chọn của người xem theo lô, số bài/tác
-- giả cho thẻ cuộc thi. Xem migrations/archive/20260926_add_contest_ranking_and_feeds.sql. ---

create or replace function public.get_contest_ranking(
  p_contest_id uuid,
  p_limit integer,
  p_after_rank integer default null,
  p_after_submitted_at timestamptz default null,
  p_after_id uuid default null
) returns table (
  submission_id uuid,
  book_id uuid,
  author_id uuid,
  value integer,
  submitted_at timestamptz,
  rank integer,
  tied boolean
)
language sql
stable
security definer
set search_path = public
as $$
  with entries as (
    select s.id, s.book_id, s.author_id, s.submitted_at
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id and c.status <> 'draft'
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    where s.contest_id = p_contest_id
      and s.status in ('eligible', 'shortlisted')
  ),
  votes as (
    select v.submission_id, count(*)::integer as n
    from public.contest_votes v
    where v.contest_id = p_contest_id
    group by v.submission_id
  ),
  ranked as (
    select e.id, e.book_id, e.author_id, e.submitted_at,
           coalesce(v.n, 0) as value,
           (rank() over (order by coalesce(v.n, 0) desc))::integer as rank,
           count(*) over (partition by coalesce(v.n, 0)) > 1 as tied
    from entries e
    left join votes v on v.submission_id = e.id
  )
  select r.id, r.book_id, r.author_id, r.value, r.submitted_at, r.rank, r.tied
  from ranked r
  where p_after_id is null
     or r.rank > p_after_rank
     or (r.rank = p_after_rank and (r.submitted_at, r.id) > (p_after_submitted_at, p_after_id))
  order by r.value desc, r.submitted_at asc, r.id asc
  limit least(greatest(coalesce(p_limit, 20), 1), 100);
$$;

revoke execute on function public.get_contest_ranking(uuid, integer, integer, timestamptz, uuid) from public, anon, authenticated;
grant execute on function public.get_contest_ranking(uuid, integer, integer, timestamptz, uuid) to service_role;

create or replace function public.get_contest_entries(
  p_contest_id uuid,              -- null = mọi cuộc thi công khai đang diễn ra (hub)
  p_sort text,                    -- 'new' | 'discover' | 'az'
  p_seed text,                    -- chỉ dùng cho 'discover'
  p_genre text,                   -- null = mọi thể loại
  p_limit integer,
  p_after_key text default null,  -- sort_key của dòng cuối trang trước
  p_after_id uuid default null,
  p_viewer_id uuid default null
) returns table (
  submission_id uuid,
  contest_id uuid,
  book_id uuid,
  author_id uuid,
  status public.contest_submission_status,
  submitted_at timestamptz,
  sort_key text,
  viewer_has_voted boolean,
  viewer_completed_chapter boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 100);
  v_after_ts timestamptz;
begin
  if p_sort not in ('new', 'discover', 'az') then
    raise exception 'Unknown sort %', p_sort using hint = 'invalid_sort';
  end if;
  if p_sort = 'discover' and coalesce(p_seed, '') = '' then
    raise exception 'Discover feed needs a seed' using hint = 'invalid_sort';
  end if;
  -- Ép kiểu cursor TRƯỚC truy vấn: OR trong SQL không đảm bảo đánh giá ngắn
  -- mạch, nên không được để p_after_key::timestamptz chạy trên cursor md5/tựa.
  if p_sort = 'new' and p_after_id is not null then
    begin
      v_after_ts := p_after_key::timestamptz;
    exception when others then
      raise exception 'Invalid cursor' using hint = 'invalid_cursor';
    end;
  end if;

  return query
  with entries as (
    select s.id, s.contest_id, s.book_id, s.author_id, s.status, s.submitted_at,
           case p_sort
             when 'new' then to_char(s.submitted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
             when 'discover' then md5(s.id::text || p_seed)
             else lower(b.title)
           end as sort_key
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    where s.status in ('eligible', 'shortlisted')
      and (
        (p_contest_id is not null and s.contest_id = p_contest_id and c.status <> 'draft')
        or (p_contest_id is null and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging'))
      )
      and (p_genre is null or b.genre = p_genre)
  ),
  page as (
    select e.* from entries e
    where p_after_id is null
       or (p_sort = 'new' and (e.submitted_at, e.id) < (v_after_ts, p_after_id))
       or (p_sort <> 'new' and (e.sort_key, e.id) > (p_after_key, p_after_id))
    order by
      case when p_sort = 'new' then e.submitted_at end desc,
      case when p_sort = 'new' then e.id end desc,
      case when p_sort <> 'new' then e.sort_key end asc,
      case when p_sort <> 'new' then e.id end asc
    limit v_limit
  )
  select p.id, p.contest_id, p.book_id, p.author_id, p.status, p.submitted_at, p.sort_key,
         p_viewer_id is not null and exists (
           select 1 from public.contest_votes v where v.submission_id = p.id and v.user_id = p_viewer_id
         ),
         p_viewer_id is not null and exists (
           select 1 from public.reading_history rh
           join public.chapters ch on ch.id = rh.chapter_id
           where rh.user_id = p_viewer_id and ch.book_id = p.book_id and ch.published and ch.removed_at is null
         )
  from page p
  order by
    case when p_sort = 'new' then p.submitted_at end desc,
    case when p_sort = 'new' then p.id end desc,
    case when p_sort <> 'new' then p.sort_key end asc,
    case when p_sort <> 'new' then p.id end asc;
end;
$$;

revoke execute on function public.get_contest_entries(uuid, text, text, text, integer, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.get_contest_entries(uuid, text, text, text, integer, text, uuid, uuid) to service_role;

create or replace function public.get_contest_summaries(p_contest_ids uuid[])
returns table (contest_id uuid, entry_count integer, author_count integer)
language sql
stable
security definer
set search_path = public
as $$
  select c.id,
         count(s.id)::integer,
         count(distinct s.author_id)::integer
  from unnest(p_contest_ids) as c(id)
  left join public.contest_submissions s
    on s.contest_id = c.id
   and s.status in ('eligible', 'shortlisted')
   and exists (select 1 from public.books b where b.id = s.book_id and b.published and b.deleted_at is null)
  group by c.id;
$$;

revoke execute on function public.get_contest_summaries(uuid[]) from public, anon, authenticated;
grant execute on function public.get_contest_summaries(uuid[]) to service_role;

-- --- Contest Engine — cờ "Cần bổ sung" (Q2): gắn / xử lý cờ trong
-- contest_submissions.review_flags, khoá dòng + kiểm admin trong DB, không
-- đổi status bài (D4). Xem migrations/archive/20260926_add_contest_review_flags.sql. ---

create or replace function public.add_contest_review_flag(
  p_submission_id uuid,
  p_admin_id uuid,
  p_code text,
  p_message text,
  p_fix_by timestamptz,
  p_visible_to_author boolean default true
) returns public.contest_submissions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
begin
  if p_admin_id is not null and not exists (
    select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')
  ) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  if coalesce(p_code, '') !~ '^[a-z0-9_]+$' then
    raise exception 'Flag code must be snake_case' using hint = 'invalid_flag';
  end if;
  if coalesce(btrim(p_message), '') = '' then
    raise exception 'A message is required' using hint = 'reason_required';
  end if;

  select * into v_sub from public.contest_submissions where id = p_submission_id for update;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  if v_sub.status not in ('submitted', 'eligible', 'shortlisted') then
    raise exception 'Only active entries can be flagged' using hint = 'not_allowed';
  end if;
  -- Không gắn trùng một mã đang mở (hệ thống kiểm lại nhiều lần vẫn chỉ 1 cờ).
  if exists (
    select 1 from jsonb_array_elements(v_sub.review_flags) f
    where f ->> 'code' = p_code and f -> 'resolved_at' = 'null'::jsonb
  ) then
    raise exception 'An open flag with this code already exists' using hint = 'flag_exists';
  end if;

  update public.contest_submissions
     set review_flags = review_flags || jsonb_build_array(jsonb_build_object(
           'id', gen_random_uuid(),
           'code', p_code,
           'source', case when p_admin_id is null then 'system' else 'admin' end,
           'message', btrim(p_message),
           'visible_to_author', coalesce(p_visible_to_author, true),
           'fix_by', p_fix_by,
           'created_at', now(),
           'created_by', p_admin_id,
           'resolved_at', null,
           'resolved_by', null,
           'resolution', null))
   where id = p_submission_id
  returning * into v_sub;
  return v_sub;
end;
$$;

revoke execute on function public.add_contest_review_flag(uuid, uuid, text, text, timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.add_contest_review_flag(uuid, uuid, text, text, timestamptz, boolean) to service_role;

-- fixed = tác giả đã sửa; dismissed = cờ không còn đúng; escalated = chuyển
-- sang xử lý loại bài (admin đổi status riêng bằng set_contest_submission_status).
create or replace function public.resolve_contest_review_flag(
  p_submission_id uuid,
  p_flag_id uuid,
  p_admin_id uuid,
  p_resolution text
) returns public.contest_submissions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_found boolean;
begin
  if p_admin_id is not null and not exists (
    select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')
  ) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  if p_resolution is null or p_resolution not in ('fixed', 'dismissed', 'escalated') then
    raise exception 'Unknown resolution %', p_resolution using hint = 'invalid_flag';
  end if;

  select * into v_sub from public.contest_submissions where id = p_submission_id for update;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;

  select exists (
    select 1 from jsonb_array_elements(v_sub.review_flags) f
    where f ->> 'id' = p_flag_id::text and f -> 'resolved_at' = 'null'::jsonb
  ) into v_found;
  if not v_found then
    raise exception 'Open flag % not found', p_flag_id using hint = 'flag_not_found';
  end if;

  update public.contest_submissions
     set review_flags = (
       select coalesce(jsonb_agg(
         case when f ->> 'id' = p_flag_id::text
              then f || jsonb_build_object('resolved_at', now(), 'resolved_by', p_admin_id, 'resolution', p_resolution)
              else f end
         order by ord), '[]'::jsonb)
       from jsonb_array_elements(v_sub.review_flags) with ordinality as t(f, ord)
     )
   where id = p_submission_id
  returning * into v_sub;
  return v_sub;
end;
$$;

revoke execute on function public.resolve_contest_review_flag(uuid, uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.resolve_contest_review_flag(uuid, uuid, uuid, text) to service_role;

-- --- Contest Engine — bản chụp bài dự thi lúc đóng nhận bài (D3, Q1):
-- snapshot-on-write (trigger BEFORE trên chapters/books chụp bản TRƯỚC khi
-- sửa ở lần ghi đầu tiên sau hạn) + snapshot_contest_submissions() cho sách
-- không bị sửa; purge_contest_snapshots() dọn theo nội dung đã gỡ. Chỉ
-- service-role đọc. Xem migrations/archive/20260926_add_contest_snapshots.sql. ---

create table if not exists public.contest_submission_snapshots (
  id uuid primary key default gen_random_uuid(),
  submission_id uuid not null,
  contest_id uuid not null,
  reason text not null check (reason in ('submission_closed', 'manual')),
  taken_at timestamptz not null default now(),
  book_title text not null,
  synopsis text,
  genre text,
  tags text[] not null default '{}',
  chapter_count integer not null default 0,
  total_words integer not null default 0,
  content_purged_at timestamptz,
  constraint contest_submission_snapshots_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete restrict,
  constraint contest_submission_snapshots_once unique (submission_id, reason)
);

create index if not exists contest_submission_snapshots_contest_idx
  on public.contest_submission_snapshots (contest_id);

create table if not exists public.contest_submission_snapshot_chapters (
  id uuid primary key default gen_random_uuid(),
  snapshot_id uuid not null references public.contest_submission_snapshots (id) on delete cascade,
  -- set null: chương nháp có thể bị xoá thật; bản chụp vẫn giữ nội dung đã chấm.
  chapter_id uuid references public.chapters (id) on delete set null,
  order_index integer not null,
  title text not null,
  content text not null,
  word_count integer not null,
  content_hash text not null,           -- sha256 hex của content lúc chụp
  content_purged_at timestamptz
);

create index if not exists contest_submission_snapshot_chapters_snapshot_idx
  on public.contest_submission_snapshot_chapters (snapshot_id, order_index);
create index if not exists contest_submission_snapshot_chapters_chapter_idx
  on public.contest_submission_snapshot_chapters (chapter_id);

alter table public.contest_submission_snapshots enable row level security;
alter table public.contest_submission_snapshot_chapters enable row level security;
revoke all on public.contest_submission_snapshots, public.contest_submission_snapshot_chapters from anon, authenticated;

-- Có bài dự thi nào của sách đang chờ chụp không (đường nóng của trigger).
create or replace function public.contest_book_needs_snapshot(p_book_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    where s.book_id = p_book_id
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging')
      and (c.status <> 'submission_open' or now() >= c.submission_end)
      and not exists (
        select 1 from public.contest_submission_snapshots x
        where x.submission_id = s.id and x.reason = 'submission_closed'
      )
  );
$$;

-- Chụp mọi bài đang chờ của 1 sách. p_old_chapter / p_old_book: giá trị
-- TRƯỚC KHI SỬA của dòng đang được ghi (null = chụp đúng trạng thái hiện tại).
-- p_submission_id: chỉ chụp 1 bài (cron); null = mọi bài đang chờ của sách.
create or replace function public.take_contest_snapshots_for_book(
  p_book_id uuid,
  p_old_chapter public.chapters default null,
  p_old_book public.books default null,
  p_submission_id uuid default null
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_book public.books;
  v_sub record;
  v_snap uuid;
  v_count integer := 0;
begin
  if (p_old_book).id is not null then
    v_book := p_old_book;
  else
    select * into v_book from public.books where id = p_book_id;
  end if;
  if v_book.id is null then
    return 0;
  end if;

  for v_sub in
    select s.id, s.contest_id
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    where s.book_id = p_book_id
      and (p_submission_id is null or s.id = p_submission_id)
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging')
      and (c.status <> 'submission_open' or now() >= c.submission_end)
      and not exists (
        select 1 from public.contest_submission_snapshots x
        where x.submission_id = s.id and x.reason = 'submission_closed'
      )
  loop
    v_snap := null;
    insert into public.contest_submission_snapshots (submission_id, contest_id, reason, book_title, synopsis, genre, tags)
    values (v_sub.id, v_sub.contest_id, 'submission_closed', v_book.title, v_book.synopsis, v_book.genre, coalesce(v_book.tags, '{}'))
    on conflict (submission_id, reason) do nothing
    returning id into v_snap;
    continue when v_snap is null;

    insert into public.contest_submission_snapshot_chapters (snapshot_id, chapter_id, order_index, title, content, word_count, content_hash)
    select v_snap, ch.id, ch.order_index, ch.title, ch.content,
           public.contest_word_count(ch.content),
           encode(sha256(convert_to(ch.content, 'UTF8')), 'hex')
    from (
      select c.id, c.order_index, c.title, c.content
      from public.chapters c
      where c.book_id = p_book_id and c.published and c.removed_at is null
        and ((p_old_chapter).id is null or c.id <> (p_old_chapter).id)
      union all
      select (p_old_chapter).id, (p_old_chapter).order_index, (p_old_chapter).title, (p_old_chapter).content
      where (p_old_chapter).id is not null
        and (p_old_chapter).book_id = p_book_id
        and (p_old_chapter).published
        and (p_old_chapter).removed_at is null
    ) ch;

    update public.contest_submission_snapshots s
       set chapter_count = t.n, total_words = t.words
      from (
        select count(*)::integer as n, coalesce(sum(word_count), 0)::integer as words
        from public.contest_submission_snapshot_chapters where snapshot_id = v_snap
      ) t
     where s.id = v_snap;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke execute on function public.contest_book_needs_snapshot(uuid) from public, anon, authenticated;
grant execute on function public.contest_book_needs_snapshot(uuid) to service_role;
revoke execute on function public.take_contest_snapshots_for_book(uuid, public.chapters, public.books, uuid) from public, anon, authenticated;
grant execute on function public.take_contest_snapshots_for_book(uuid, public.chapters, public.books, uuid) to service_role;

-- Trigger trên chapters: bắt sửa/xuất bản/gỡ chương, đổi thứ tự
-- (reorder_book_chapters), thêm chương mới (chương mới không vào bản chụp).
create or replace function public.chapters_snapshot_before_write()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Cron dọn nội dung đã gỡ/xoá: không phải chỉnh sửa của tác giả.
  if tg_op = 'UPDATE' and new.content_purged_at is not null and old.content_purged_at is null then
    return new;
  end if;
  if public.contest_book_needs_snapshot(new.book_id) then
    if tg_op = 'UPDATE' then
      perform public.take_contest_snapshots_for_book(new.book_id, old, null, null);
    else
      perform public.take_contest_snapshots_for_book(new.book_id, null, null, null);
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists chapters_snapshot_before_write on public.chapters;
create trigger chapters_snapshot_before_write
  before insert or update on public.chapters
  for each row execute function public.chapters_snapshot_before_write();

-- Trigger trên books: tựa / tóm tắt / thể loại / tag nằm trong bản chụp.
create or replace function public.books_snapshot_before_write()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.content_purged_at is not null and old.content_purged_at is null then
    return new;
  end if;
  if public.contest_book_needs_snapshot(new.id) then
    perform public.take_contest_snapshots_for_book(new.id, null, old, null);
  end if;
  return new;
end;
$$;

drop trigger if exists books_snapshot_before_write on public.books;
create trigger books_snapshot_before_write
  before update of title, synopsis, genre, tags on public.books
  for each row execute function public.books_snapshot_before_write();

-- Cron / admin đóng nhận bài: chụp mọi bài của cuộc thi chưa có bản chụp
-- (sách không bị sửa từ lúc hạn). Idempotent nhờ unique (submission_id, reason).
create or replace function public.snapshot_contest_submissions(p_contest_id uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub record;
  v_count integer := 0;
begin
  for v_sub in
    select s.id, s.book_id
    from public.contest_submissions s
    where s.contest_id = p_contest_id
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and not exists (
        select 1 from public.contest_submission_snapshots x
        where x.submission_id = s.id and x.reason = 'submission_closed'
      )
  loop
    v_count := v_count + public.take_contest_snapshots_for_book(v_sub.book_id, null, null, v_sub.id);
  end loop;
  return v_count;
end;
$$;

revoke execute on function public.snapshot_contest_submissions(uuid) from public, anon, authenticated;
grant execute on function public.snapshot_contest_submissions(uuid) to service_role;

-- Dọn bản chụp cùng nội dung đã gỡ/xoá quá hạn (gọi từ cron
-- purge-deleted-content SAU khi dọn chương/sách) — không để bản chụp thành
-- đường giữ lại nội dung vi phạm.
create or replace function public.purge_contest_snapshots(p_book_ids uuid[], p_chapter_ids uuid[])
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  update public.contest_submission_snapshot_chapters sc
     set content = '', content_purged_at = now()
   where sc.content_purged_at is null
     and (
       sc.chapter_id = any (coalesce(p_chapter_ids, '{}'))
       or sc.snapshot_id in (
         select x.id from public.contest_submission_snapshots x
         join public.contest_submissions s on s.id = x.submission_id
         where s.book_id = any (coalesce(p_book_ids, '{}'))
       )
     );
  get diagnostics v_count = row_count;

  update public.contest_submission_snapshots x
     set synopsis = null, content_purged_at = now()
    from public.contest_submissions s
   where s.id = x.submission_id
     and s.book_id = any (coalesce(p_book_ids, '{}'))
     and x.content_purged_at is null;
  return v_count;
end;
$$;

revoke execute on function public.purge_contest_snapshots(uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.purge_contest_snapshots(uuid[], uuid[]) to service_role;

-- --- Contest Engine — admin chi trả giải thủ công (D10, Q6): pay_contest_award()
-- khoá dòng giải, kiểm đã công bố / chưa thu hồi / chưa chi, rồi gọi
-- grant_platform_bonus() (sổ cái ví). Xem migrations/archive/20260926_add_contest_award_payout.sql. ---

do $$ begin
  alter table public.contest_awards
    add constraint contest_awards_payout_transaction_fk
    foreign key (payout_transaction_id) references public.transactions (id);
exception when duplicate_object then null; end $$;

create or replace function public.pay_contest_award(p_award_id uuid, p_admin_id uuid)
returns public.contest_awards
language plpgsql
security definer
set search_path = public
as $$
declare
  v_award public.contest_awards;
  v_contest public.contests;
  v_author uuid;
  v_txn public.transactions;
begin
  if p_admin_id is null or not exists (
    select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')
  ) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;

  select * into v_award from public.contest_awards where id = p_award_id for update;
  if not found then
    raise exception 'Award % not found', p_award_id using hint = 'award_not_found';
  end if;
  select * into v_contest from public.contests where id = v_award.contest_id;

  if v_contest.status not in ('results', 'archived')
     or v_contest.results_published_at is null or v_contest.results_published_at > now() then
    raise exception 'Results are not published yet' using hint = 'results_not_published';
  end if;
  if v_award.revoked_at is not null then
    raise exception 'Award was revoked' using hint = 'award_revoked';
  end if;
  if v_award.payout_transaction_id is not null then
    raise exception 'Award already paid' using hint = 'award_already_paid';
  end if;
  if v_award.prize_tokens <= 0 then
    raise exception 'Award has no token prize' using hint = 'award_no_tokens';
  end if;

  select author_id into v_author from public.contest_submissions where id = v_award.submission_id;

  v_txn := public.grant_platform_bonus(
    p_admin_id,
    v_author,
    v_award.prize_tokens,
    format('Giải %s — %s', v_award.award_name, v_contest.title)
  );

  update public.contest_awards
     set payout_transaction_id = v_txn.id, paid_at = now()
   where id = p_award_id
  returning * into v_award;
  return v_award;
end;
$$;

revoke execute on function public.pay_contest_award(uuid, uuid) from public, anon, authenticated;
grant execute on function public.pay_contest_award(uuid, uuid) to service_role;

-- --- Contest Engine Phase 2, Slice 2.2: tín hiệu hợp lệ (meaningful read,
-- độc giả hợp lệ, phiếu đã lọc), tín hiệu gian lận, bảng điểm cache làm mới
-- lười 15 phút + chốt khi công bố kết quả. Xem
-- migrations/archive/20260926_add_contest_scores.sql (mục 4 của migration — chuyển
-- cuộc thi chưa mở bình chọn sang popular-v2 — là dữ liệu, không ở đây). ---

-- ---------------------------------------------------------------------
-- 1. Tín hiệu gian lận (P10)
-- ---------------------------------------------------------------------
create table if not exists public.contest_fraud_signals (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null references public.contests (id) on delete cascade,
  user_id uuid references auth.users (id) on delete cascade,
  submission_id uuid,
  signal_code text not null check (signal_code ~ '^[a-z0-9_]+$'),
  severity text not null default 'medium' check (severity in ('low', 'medium', 'high')),
  evidence jsonb not null default '{}'::jsonb check (jsonb_typeof(evidence) = 'object'),
  -- 'open' = chờ admin; chỉ 'confirmed' mới loại phiếu / độc giả khỏi điểm.
  status text not null default 'open' check (status in ('open', 'confirmed', 'dismissed')),
  reviewed_by uuid references auth.users (id),
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  constraint contest_fraud_signals_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete cascade,
  constraint contest_fraud_signals_target check (user_id is not null or submission_id is not null),
  constraint contest_fraud_signals_reviewed check ((status = 'open') = (reviewed_at is null))
);

create index if not exists contest_fraud_signals_contest_status_idx
  on public.contest_fraud_signals (contest_id, status, created_at desc);
create index if not exists contest_fraud_signals_confirmed_user_idx
  on public.contest_fraud_signals (contest_id, user_id) where status = 'confirmed';

-- ---------------------------------------------------------------------
-- 2. Bảng điểm cache + trạng thái tính
-- ---------------------------------------------------------------------
create table if not exists public.contest_submission_scores (
  submission_id uuid primary key,
  contest_id uuid not null,
  raw_votes integer not null default 0 check (raw_votes >= 0),
  filtered_votes integer not null default 0 check (filtered_votes >= 0),
  valid_readers integer not null default 0 check (valid_readers >= 0),
  readers_7d integer not null default 0 check (readers_7d >= 0),
  readers_prev_7d integer not null default 0 check (readers_prev_7d >= 0),
  computed_at timestamptz not null default now(),
  constraint contest_submission_scores_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete cascade
);

create index if not exists contest_submission_scores_contest_idx on public.contest_submission_scores (contest_id);

create table if not exists public.contest_score_state (
  contest_id uuid primary key references public.contests (id) on delete cascade,
  refreshed_at timestamptz,
  -- Chốt lúc công bố kết quả — sau mốc này bảng điểm không bao giờ đổi.
  frozen_at timestamptz,
  -- Ngưỡng đã dùng ở lần tính gần nhất (bằng chứng khi xem lại kết quả).
  params jsonb not null default '{}'::jsonb
);

-- Chỉ service-role (route/cron) đọc/ghi — không lộ số phiếu đang ẩn (Q3).
alter table public.contest_fraud_signals enable row level security;
alter table public.contest_submission_scores enable row level security;
alter table public.contest_score_state enable row level security;
revoke all on public.contest_fraud_signals, public.contest_submission_scores, public.contest_score_state
  from anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. Tính điểm
-- ---------------------------------------------------------------------
-- p_force: bỏ qua mốc 15 phút (cron 0h, chốt kết quả). p_freeze: chốt sau lần
-- tính này — chỉ khi đã công bố kết quả. Trả trạng thái hiện tại; nếu một
-- lần tính khác đang chạy thì trả ngay trạng thái cũ (không chờ).
create or replace function public.refresh_contest_scores(
  p_contest_id uuid,
  p_force boolean default false,
  p_freeze boolean default false
) returns public.contest_score_state
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_state public.contest_score_state;
  -- Mặc định giống DEFAULT_SCORING_CONFIG (config.ts): cuộc thi tạo trước
  -- Slice 2.2 không có các khoá này trong scoring_config.
  v_ratio numeric;
  v_min_seconds integer;
  v_wpm integer;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if p_freeze and not (v_contest.status in ('results', 'archived') and v_contest.results_published_at is not null) then
    raise exception 'Scores can only be frozen after results are published' using hint = 'scores_not_final';
  end if;

  insert into public.contest_score_state (contest_id) values (p_contest_id) on conflict (contest_id) do nothing;
  select * into v_state from public.contest_score_state where contest_id = p_contest_id for update skip locked;
  if v_state.contest_id is null then
    -- Lần tính khác đang giữ khoá.
    select * into v_state from public.contest_score_state where contest_id = p_contest_id;
    return v_state;
  end if;
  if v_state.frozen_at is not null then
    return v_state;
  end if;
  if not p_force and v_state.refreshed_at is not null and v_state.refreshed_at > now() - interval '15 minutes' then
    return v_state;
  end if;

  v_ratio := coalesce((v_contest.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4);
  v_min_seconds := coalesce((v_contest.scoring_config ->> 'meaningful_read_min_seconds')::integer, 30);
  v_wpm := coalesce((v_contest.scoring_config ->> 'reading_words_per_minute')::integer, 250);

  with entries as (
    select s.id, s.book_id, s.author_id
    from public.contest_submissions s
    where s.contest_id = p_contest_id
  ),
  sessions as (
    select e.id as submission_id, rs.user_id, rs.chapter_id, rs.active_seconds, rs.start_time, rs.end_time, rs.id as session_id
    from entries e
    join public.reading_sessions rs on rs.book_id = e.book_id
    where rs.start_time >= v_contest.submission_start
      and rs.user_id <> e.author_id
      and rs.active_seconds > 0
  ),
  -- Chỉ đếm chữ cho chương thật sự có người đọc — không quét cả cuộc thi.
  chapter_need as (
    select ch.id as chapter_id,
           greatest(v_min_seconds, ceil(v_ratio * public.contest_word_count(ch.content) * 60.0 / v_wpm))::integer as need
    from public.chapters ch
    where ch.id in (select distinct chapter_id from sessions)
      and ch.published and ch.removed_at is null
  ),
  running as (
    select s.submission_id, s.user_id, s.end_time, n.need,
           sum(s.active_seconds) over (
             partition by s.submission_id, s.user_id, s.chapter_id
             order by s.start_time, s.session_id
             rows between unbounded preceding and current row
           ) as acc
    from sessions s
    join chapter_need n on n.chapter_id = s.chapter_id
  ),
  readers as (
    select r.submission_id, r.user_id, min(r.end_time) as reached_at
    from running r
    where r.acc >= r.need
      and not exists (
        select 1 from public.contest_fraud_signals f
        where f.contest_id = p_contest_id and f.status = 'confirmed' and f.user_id = r.user_id
          and (f.submission_id is null or f.submission_id = r.submission_id)
      )
    group by r.submission_id, r.user_id
  ),
  vote_counts as (
    select v.submission_id,
           count(*)::integer as raw,
           count(*) filter (where exists (
             select 1 from readers r where r.submission_id = v.submission_id and r.user_id = v.user_id
           ))::integer as filtered
    from public.contest_votes v
    where v.contest_id = p_contest_id
    group by v.submission_id
  ),
  reader_counts as (
    select r.submission_id,
           count(*)::integer as total,
           count(*) filter (where r.reached_at >= now() - interval '7 days')::integer as d7,
           count(*) filter (where r.reached_at >= now() - interval '14 days' and r.reached_at < now() - interval '7 days')::integer as prev
    from readers r
    group by r.submission_id
  )
  insert into public.contest_submission_scores
    (submission_id, contest_id, raw_votes, filtered_votes, valid_readers, readers_7d, readers_prev_7d, computed_at)
  select e.id, p_contest_id, coalesce(vc.raw, 0), coalesce(vc.filtered, 0),
         coalesce(rc.total, 0), coalesce(rc.d7, 0), coalesce(rc.prev, 0), now()
  from entries e
  left join vote_counts vc on vc.submission_id = e.id
  left join reader_counts rc on rc.submission_id = e.id
  on conflict (submission_id) do update
    set raw_votes = excluded.raw_votes,
        filtered_votes = excluded.filtered_votes,
        valid_readers = excluded.valid_readers,
        readers_7d = excluded.readers_7d,
        readers_prev_7d = excluded.readers_prev_7d,
        computed_at = excluded.computed_at;

  update public.contest_score_state
     set refreshed_at = now(),
         frozen_at = case when p_freeze then now() else null end,
         params = jsonb_build_object(
           'meaningful_read_ratio', v_ratio,
           'meaningful_read_min_seconds', v_min_seconds,
           'reading_words_per_minute', v_wpm)
   where contest_id = p_contest_id
  returning * into v_state;
  return v_state;
end;
$$;

revoke execute on function public.refresh_contest_scores(uuid, boolean, boolean) from public, anon, authenticated;
grant execute on function public.refresh_contest_scores(uuid, boolean, boolean) to service_role;

-- BXH đọc từ bảng điểm cache — cùng quy tắc với get_contest_ranking (rank()
-- toàn cục, value desc / submitted_at asc / id asc, keyset theo hạng).
--   'popular'  = phiếu đã lọc (popular-v2 — dùng khi đã chốt kết quả)
--   'trending' = độc giả hợp lệ mới trong 7 ngày (P4 — Slice 2.3)
create or replace function public.get_contest_score_ranking(
  p_contest_id uuid,
  p_kind text,
  p_limit integer,
  p_after_rank integer default null,
  p_after_submitted_at timestamptz default null,
  p_after_id uuid default null
) returns table (
  submission_id uuid,
  book_id uuid,
  author_id uuid,
  value integer,
  submitted_at timestamptz,
  rank integer,
  tied boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_kind not in ('popular', 'trending') then
    raise exception 'Unknown ranking kind %', p_kind using hint = 'invalid_sort';
  end if;

  return query
  with entries as (
    select s.id, s.book_id, s.author_id, s.submitted_at,
           coalesce(case p_kind when 'popular' then sc.filtered_votes else sc.readers_7d end, 0) as value
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id and c.status <> 'draft'
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    left join public.contest_submission_scores sc on sc.submission_id = s.id
    where s.contest_id = p_contest_id
      and s.status in ('eligible', 'shortlisted')
  ),
  ranked as (
    select e.id, e.book_id, e.author_id, e.submitted_at, e.value,
           (rank() over (order by e.value desc))::integer as rnk,
           count(*) over (partition by e.value) > 1 as is_tied
    from entries e
  )
  select r.id, r.book_id, r.author_id, r.value, r.submitted_at, r.rnk, r.is_tied
  from ranked r
  where p_after_id is null
     or r.rnk > p_after_rank
     or (r.rnk = p_after_rank and (r.submitted_at, r.id) > (p_after_submitted_at, p_after_id))
  order by r.value desc, r.submitted_at asc, r.id asc
  limit least(greatest(coalesce(p_limit, 20), 1), 100);
end;
$$;

revoke execute on function public.get_contest_score_ranking(uuid, text, integer, integer, timestamptz, uuid) from public, anon, authenticated;
grant execute on function public.get_contest_score_ranking(uuid, text, integer, integer, timestamptz, uuid) to service_role;

-- --- Contest Engine Phase 2, Slice 2.3: hàng "Đang được chú ý", "Đang tăng
-- tốc" và 2 nhóm ứng viên "Viên ngọc ẩn" (80/20 chọn ở src/lib/contests/signals.ts).
-- Xem migrations/archive/20260926_add_contest_signal_feeds.sql. ---

create or replace function public.get_contest_signal_feed(
  p_contest_id uuid,
  p_kind text,          -- 'attention' | 'trending'
  p_limit integer
) returns table (
  submission_id uuid,
  book_id uuid,
  valid_readers integer,
  readers_7d integer,
  readers_prev_7d integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_kind not in ('attention', 'trending') then
    raise exception 'Unknown feed kind %', p_kind using hint = 'invalid_sort';
  end if;

  return query
  select s.id, s.book_id, sc.valid_readers, sc.readers_7d, sc.readers_prev_7d
  from public.contest_submissions s
  join public.contests c on c.id = s.contest_id and c.status <> 'draft'
  join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
  join public.contest_submission_scores sc on sc.submission_id = s.id
  where s.contest_id = p_contest_id
    and s.status in ('eligible', 'shortlisted')
    and (case when p_kind = 'attention' then sc.valid_readers else sc.readers_7d end) > 0
  order by (case when p_kind = 'attention' then sc.valid_readers else sc.readers_7d end) desc,
           s.submitted_at asc, s.id asc
  limit least(greatest(coalesce(p_limit, 10), 1), 50);
end;
$$;

revoke execute on function public.get_contest_signal_feed(uuid, text, integer) from public, anon, authenticated;
grant execute on function public.get_contest_signal_feed(uuid, text, integer) to service_role;

create or replace function public.get_contest_hidden_gem_pools(
  p_contest_id uuid,
  p_seed text,
  p_max_readers integer,
  p_pool_limit integer
) returns table (
  submission_id uuid,
  book_id uuid,
  pool text             -- 'low_readers' | 'low_views'
)
language sql
stable
security definer
set search_path = public
as $$
  with entries as (
    select s.id, s.book_id, s.submitted_at, b.view_count,
           coalesce(sc.valid_readers, 0) as readers
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id and c.status <> 'draft'
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    left join public.contest_submission_scores sc on sc.submission_id = s.id
    where s.contest_id = p_contest_id
      and s.status in ('eligible', 'shortlisted')
  ),
  top_views as (
    select e.id from entries e
    order by e.view_count desc, e.submitted_at asc, e.id asc
    limit 10
  ),
  low_readers as (
    select e.id, e.book_id, 'low_readers'::text as pool
    from entries e
    where e.readers < p_max_readers
    order by md5(e.id::text || p_seed)
    limit least(greatest(coalesce(p_pool_limit, 20), 1), 50)
  ),
  low_views as (
    select e.id, e.book_id, 'low_views'::text as pool
    from entries e
    where e.id not in (select t.id from top_views t)
    order by md5(e.id::text || p_seed)
    limit least(greatest(coalesce(p_pool_limit, 20), 1), 50)
  )
  select id, book_id, pool from low_readers
  union all
  select id, book_id, pool from low_views;
$$;

revoke execute on function public.get_contest_hidden_gem_pools(uuid, text, integer, integer) from public, anon, authenticated;
grant execute on function public.get_contest_hidden_gem_pools(uuid, text, integer, integer) to service_role;

-- --- Contest Engine Phase 2, Slice 2.4: phát hiện tín hiệu gian lận (bình
-- chọn dồn dập, tài khoản vừa đủ tuổi bầu hàng loạt) + admin xét. Hệ thống chỉ
-- gắn tín hiệu; chỉ tín hiệu đã xác nhận mới loại khỏi điểm (P10). Xem
-- migrations/archive/20260926_add_contest_fraud_detection.sql. ---

create unique index if not exists contest_fraud_signals_dedupe_idx
  on public.contest_fraud_signals (
    contest_id,
    signal_code,
    coalesce(user_id, '00000000-0000-0000-0000-000000000000'::uuid),
    coalesce(submission_id, '00000000-0000-0000-0000-000000000000'::uuid)
  );

-- Trả số tín hiệu mới. Chỉ quét cuộc thi đang/đã bình chọn chưa công bố.
create or replace function public.detect_contest_fraud_signals(
  p_contest_id uuid,
  p_rapid_votes integer,
  p_rapid_minutes integer,
  p_new_account_grace_days integer,
  p_new_account_votes integer
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_min_age integer;
  v_created integer := 0;
  v_rows integer;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.status not in ('submission_open', 'submission_closed', 'community_voting', 'judging') then
    return 0;
  end if;
  -- Hai lần quét cùng lúc (admin + cron) không gắn trùng.
  perform pg_advisory_xact_lock(hashtext('contest_fraud:' || p_contest_id::text));
  v_min_age := coalesce((v_contest.vote_rules ->> 'min_account_age_days')::integer, 7);

  -- rapid_voting: cửa sổ bắt đầu ở mỗi phiếu, lấy cửa sổ đông nhất của từng người.
  with windows as (
    select v1.user_id, v1.created_at as window_start,
           (select count(*) from public.contest_votes v2
             where v2.contest_id = p_contest_id and v2.user_id = v1.user_id
               and v2.created_at >= v1.created_at
               and v2.created_at < v1.created_at + make_interval(mins => p_rapid_minutes))::integer as n
    from public.contest_votes v1
    where v1.contest_id = p_contest_id
  ),
  best as (
    select distinct on (w.user_id) w.user_id, w.window_start, w.n
    from windows w
    order by w.user_id, w.n desc, w.window_start
  )
  insert into public.contest_fraud_signals (contest_id, user_id, signal_code, severity, evidence)
  select p_contest_id, b.user_id, 'rapid_voting',
         case when b.n >= 2 * p_rapid_votes then 'high' else 'medium' end,
         jsonb_build_object('votes_in_window', b.n, 'window_minutes', p_rapid_minutes, 'window_start', b.window_start)
  from best b
  where b.n >= p_rapid_votes
    and not exists (
      select 1 from public.contest_fraud_signals f
      where f.contest_id = p_contest_id and f.signal_code = 'rapid_voting'
        and f.user_id = b.user_id and f.submission_id is null
    );
  get diagnostics v_rows = row_count;
  v_created := v_created + v_rows;

  insert into public.contest_fraud_signals (contest_id, user_id, signal_code, severity, evidence)
  select p_contest_id, s.user_id, 'new_account_mass_voting', 'medium',
         jsonb_build_object(
           'account_created_at', u.created_at,
           'first_vote_at', s.first_vote,
           'account_age_days_at_first_vote', round((extract(epoch from (s.first_vote - u.created_at)) / 86400.0)::numeric, 1),
           'votes', s.votes)
  from (
    select v.user_id, min(v.created_at) as first_vote, count(*)::integer as votes
    from public.contest_votes v
    where v.contest_id = p_contest_id
    group by v.user_id
  ) s
  join auth.users u on u.id = s.user_id
  where s.votes >= p_new_account_votes
    and s.first_vote < u.created_at + make_interval(days => v_min_age + p_new_account_grace_days)
    and not exists (
      select 1 from public.contest_fraud_signals f
      where f.contest_id = p_contest_id and f.signal_code = 'new_account_mass_voting'
        and f.user_id = s.user_id and f.submission_id is null
    );
  get diagnostics v_rows = row_count;
  v_created := v_created + v_rows;

  return v_created;
end;
$$;

revoke execute on function public.detect_contest_fraud_signals(uuid, integer, integer, integer, integer) from public, anon, authenticated;
grant execute on function public.detect_contest_fraud_signals(uuid, integer, integer, integer, integer) to service_role;

-- Admin xác nhận / bỏ qua / mở lại một tín hiệu. Khoá khi bảng điểm đã chốt
-- (đã công bố kết quả) — quyết định lúc đó không còn tác dụng lên điểm.
create or replace function public.review_contest_fraud_signal(
  p_signal_id uuid,
  p_admin_id uuid,
  p_status text,          -- 'confirmed' | 'dismissed' | 'open'
  p_note text
) returns public.contest_fraud_signals
language plpgsql
security definer
set search_path = public
as $$
declare
  v_signal public.contest_fraud_signals;
  v_contest_status public.contest_status;
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  if p_status is null or p_status not in ('confirmed', 'dismissed', 'open') then
    raise exception 'Invalid review status %', p_status using hint = 'invalid_input';
  end if;

  select * into v_signal from public.contest_fraud_signals where id = p_signal_id for update;
  if not found then
    raise exception 'Signal % not found', p_signal_id using hint = 'signal_not_found';
  end if;
  select status into v_contest_status from public.contests where id = v_signal.contest_id;
  if v_contest_status in ('results', 'archived') or exists (
    select 1 from public.contest_score_state st where st.contest_id = v_signal.contest_id and st.frozen_at is not null
  ) then
    raise exception 'Scores are frozen' using hint = 'signal_locked';
  end if;

  update public.contest_fraud_signals
     set status = p_status,
         reviewed_by = case when p_status = 'open' then null else p_admin_id end,
         reviewed_at = case when p_status = 'open' then null else now() end,
         review_note = nullif(btrim(coalesce(p_note, '')), '')
   where id = p_signal_id
  returning * into v_signal;
  return v_signal;
end;
$$;

revoke execute on function public.review_contest_fraud_signal(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.review_contest_fraud_signal(uuid, uuid, text, text) to service_role;

-- --- Contest Engine Phase 2, Slice 2.7: thống kê bài dự thi cho tác giả
-- (không dùng lượt xem trang; số phiếu do route ẩn/hiện theo P9). Xem
-- migrations/archive/20260926_add_contest_entry_stats.sql. ---

create or replace function public.get_contest_entry_stats(p_submission_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_start timestamptz;
  v_result jsonb;
begin
  select * into v_sub from public.contest_submissions where id = p_submission_id;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  select submission_start into v_start from public.contests where id = v_sub.contest_id;

  with chapters as (
    select ch.id, ch.title, ch.order_index,
           row_number() over (order by ch.order_index, ch.id) as pos
    from public.chapters ch
    where ch.book_id = v_sub.book_id and ch.published and ch.removed_at is null
  ),
  sessions as (
    select rs.user_id, rs.chapter_id, rs.active_seconds, rs.start_time, rs.source
    from public.reading_sessions rs
    where rs.book_id = v_sub.book_id
      and rs.start_time >= v_start
      and rs.user_id <> v_sub.author_id
      and rs.active_seconds > 0
  ),
  readers as (
    select s.user_id,
           count(distinct (s.start_time at time zone 'Asia/Ho_Chi_Minh')::date) as days
    from sessions s
    group by s.user_id
  ),
  chapter_readers as (
    select distinct s.user_id, c.pos
    from sessions s
    join chapters c on c.id = s.chapter_id
  ),
  funnel as (
    select c.id, c.title, c.pos, count(cr.user_id)::integer as readers
    from chapters c
    left join chapter_readers cr on cr.pos = c.pos
    where c.pos <= 50
    group by c.id, c.title, c.pos
  ),
  continuation as (
    select a.pos,
           count(*)::numeric as prev_readers,
           count(b.user_id)::numeric as kept
    from chapter_readers a
    left join chapter_readers b on b.user_id = a.user_id and b.pos = a.pos + 1
    where a.pos < (select max(pos) from chapters)
    group by a.pos
  ),
  first_source as (
    select distinct on (s.user_id) s.user_id, coalesce(s.source, 'other') as source
    from sessions s
    order by s.user_id, s.start_time
  ),
  last_chapter as (
    select c.id from chapters c order by c.pos desc limit 1
  ),
  comments as (
    select ac.user_id
    from public.anchored_comments ac
    join chapters c on c.id = ac.chapter_id
    where ac.created_at >= v_start and ac.user_id <> v_sub.author_id
  ),
  follows as (
    select f.created_at
    from public.author_follows f
    where f.author_id = v_sub.author_id and f.created_at >= v_start
  )
  select jsonb_build_object(
    'since', v_start,
    'chapter_count', (select count(*) from chapters),
    'readers', (select count(*) from readers),
    'return_readers', (select count(*) from readers where days >= 2),
    'completed_readers', (
      select count(distinct rh.user_id) from public.reading_history rh
      where rh.chapter_id = (select id from last_chapter)
        and rh.read_at >= v_start and rh.user_id <> v_sub.author_id),
    'continue_rate', (
      select case when (select count(*) from chapters) < 2 or count(*) = 0 then null
                  else round(avg(kept / prev_readers), 4) end
      from continuation),
    'avg_session_seconds', (select round(avg(active_seconds))::integer from sessions),
    'sources', coalesce((
      select jsonb_agg(jsonb_build_object('source', x.source, 'readers', x.n) order by x.n desc, x.source)
      from (select source, count(*)::integer as n from first_source group by source) x), '[]'::jsonb),
    'funnel', coalesce((
      select jsonb_agg(jsonb_build_object('chapter_id', f.id, 'title', f.title, 'position', f.pos, 'readers', f.readers) order by f.pos)
      from funnel f), '[]'::jsonb),
    'comments', (select count(*) from comments),
    'commenters', (select count(distinct user_id) from comments),
    'new_followers', (select count(*) from follows),
    'new_followers_7d', (select count(*) from follows where created_at >= now() - interval '7 days'),
    'valid_readers', (select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = p_submission_id),
    'readers_7d', (select sc.readers_7d from public.contest_submission_scores sc where sc.submission_id = p_submission_id)
  ) into v_result;
  return v_result;
end;
$$;

revoke execute on function public.get_contest_entry_stats(uuid) from public, anon, authenticated;
grant execute on function public.get_contest_entry_stats(uuid) to service_role;

-- --- Contest Engine Slice 2.5a: thời gian sự kiện engagement do server đặt
-- (không ghi lùi / ghi trước để rơi vào khung chấm). Xem
-- migrations/archive/20260926_add_scoring_tracking.sql. ---

-- Thời gian sự kiện do server đặt: insert → now(); update → giữ giá trị cũ.
create or replace function public.force_server_created_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
  else
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;

create or replace function public.force_server_added_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    new.added_at := now();
  else
    new.added_at := old.added_at;
  end if;
  return new;
end;
$$;

drop trigger if exists anchored_comments_server_time on public.anchored_comments;
create trigger anchored_comments_server_time
  before insert or update on public.anchored_comments
  for each row execute function public.force_server_created_at();

drop trigger if exists chapter_votes_server_time on public.chapter_votes;
create trigger chapter_votes_server_time
  before insert or update on public.chapter_votes
  for each row execute function public.force_server_created_at();

drop trigger if exists character_trope_votes_server_time on public.character_trope_votes;
create trigger character_trope_votes_server_time
  before insert or update on public.character_trope_votes
  for each row execute function public.force_server_created_at();

drop trigger if exists reading_list_items_server_time on public.reading_list_items;
create trigger reading_list_items_server_time
  before insert or update on public.reading_list_items
  for each row execute function public.force_server_added_at();

-- --- Contest Engine Slice 2.5b: khung chấm chính thức, cấu hình chấm có
-- version, giám khảo, phiếu chấm theo tiêu chí + nhật ký. Xem
-- migrations/archive/20260926_add_contest_judging.sql. ---

-- ---------------------------------------------------------------------
-- 1. Khung chấm chính thức + con trỏ version cấu hình
-- ---------------------------------------------------------------------
alter table public.contests
  add column if not exists official_scoring_start timestamptz,
  add column if not exists official_scoring_end timestamptz,
  add column if not exists scoring_config_version integer;

do $$ begin
  alter table public.contests add constraint contests_official_scoring_window check (
    (official_scoring_start is null) = (official_scoring_end is null)
    and (official_scoring_start is null or official_scoring_start < official_scoring_end)
    and (official_scoring_start is null or official_scoring_start >= submission_start));
exception when duplicate_object then null; end $$;
do $$ begin
  -- J2: khung bình chọn nằm trong khung chấm.
  alter table public.contests add constraint contests_voting_within_scoring check (
    official_scoring_start is null or voting_start is null or voting_end is null
    or (voting_start >= official_scoring_start and voting_end <= official_scoring_end));
exception when duplicate_object then null; end $$;

create or replace function public.contests_guard_scoring_window()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (new.official_scoring_start is distinct from old.official_scoring_start
      or new.official_scoring_end is distinct from old.official_scoring_end)
     and old.official_scoring_start is not null and now() >= old.official_scoring_start then
    raise exception 'Official scoring window is locked once it has started' using hint = 'scoring_window_locked';
  end if;
  return new;
end;
$$;

drop trigger if exists contests_guard_scoring_window on public.contests;
create trigger contests_guard_scoring_window
  before update on public.contests
  for each row execute function public.contests_guard_scoring_window();

-- ---------------------------------------------------------------------
-- 2. Cấu hình chấm có version
-- ---------------------------------------------------------------------
create table if not exists public.contest_scoring_configs (
  contest_id uuid not null references public.contests (id) on delete cascade,
  version integer not null check (version > 0),
  config jsonb not null check (jsonb_typeof(config) = 'object' and jsonb_typeof(config -> 'rubric') = 'array'),
  reason text,
  created_by uuid not null references auth.users (id),
  created_at timestamptz not null default now(),
  primary key (contest_id, version)
);

-- Version trước đó (null = version đầu). Thêm riêng để chạy lại được trên DB
-- đã có bảng từ bản migration trước (bản cập nhật J3, 27/09/2026 — mục 14).
alter table public.contest_scoring_configs
  add column if not exists previous_version integer;

create or replace function public.contest_scoring_configs_immutable()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Scoring config versions are immutable' using hint = 'scoring_config_immutable';
end;
$$;

drop trigger if exists contest_scoring_configs_immutable on public.contest_scoring_configs;
create trigger contest_scoring_configs_immutable
  before update or delete on public.contest_scoring_configs
  for each row execute function public.contest_scoring_configs_immutable();

-- ---------------------------------------------------------------------
-- 3. Giám khảo, phiếu chấm, nhật ký
-- ---------------------------------------------------------------------
create table if not exists public.contest_judges (
  contest_id uuid not null references public.contests (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  assigned_by uuid not null references auth.users (id),
  assigned_at timestamptz not null default now(),
  removed_at timestamptz,
  removed_by uuid references auth.users (id),
  removed_reason text,
  primary key (contest_id, user_id),
  constraint contest_judges_removed_consistent check ((removed_at is null) = (removed_by is null))
);

create table if not exists public.contest_judge_scorecards (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null,
  submission_id uuid not null,
  judge_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'draft' check (status in ('draft', 'finalized', 'invalidated')),
  total numeric(6, 2) not null default 0 check (total >= 0),
  -- Version cấu hình (rubric) lúc lưu gần nhất.
  config_version integer not null,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finalized_at timestamptz,
  invalidated_at timestamptz,
  invalidated_by uuid references auth.users (id),
  invalidated_reason text,
  constraint contest_judge_scorecards_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete cascade,
  constraint contest_judge_scorecards_finalized check ((status = 'finalized') = (finalized_at is not null)),
  constraint contest_judge_scorecards_invalidated check ((status = 'invalidated') = (invalidated_at is not null))
);

-- Mỗi giám khảo 1 phiếu còn hiệu lực / bài; phiếu đã huỷ giữ lại làm lịch sử.
create unique index if not exists contest_judge_scorecards_active_key
  on public.contest_judge_scorecards (contest_id, submission_id, judge_id) where status <> 'invalidated';
create index if not exists contest_judge_scorecards_contest_idx
  on public.contest_judge_scorecards (contest_id, submission_id);

create table if not exists public.contest_judge_criterion_scores (
  scorecard_id uuid not null references public.contest_judge_scorecards (id) on delete cascade,
  criterion_code text not null check (criterion_code ~ '^[a-z0-9_]+$'),
  score numeric(6, 2) not null check (score >= 0),
  primary key (scorecard_id, criterion_code)
);

create table if not exists public.contest_judge_score_events (
  id uuid primary key default gen_random_uuid(),
  scorecard_id uuid not null references public.contest_judge_scorecards (id) on delete cascade,
  contest_id uuid not null references public.contests (id) on delete cascade,
  actor_id uuid not null references auth.users (id),
  action text not null check (action in ('save_draft', 'finalize', 'reopen', 'invalidate')),
  before jsonb,
  after jsonb,
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists contest_judge_score_events_scorecard_idx
  on public.contest_judge_score_events (scorecard_id, created_at);

alter table public.contest_scoring_configs enable row level security;
alter table public.contest_judges enable row level security;
alter table public.contest_judge_scorecards enable row level security;
alter table public.contest_judge_criterion_scores enable row level security;
alter table public.contest_judge_score_events enable row level security;
revoke all on public.contest_scoring_configs, public.contest_judges, public.contest_judge_scorecards,
  public.contest_judge_criterion_scores, public.contest_judge_score_events from anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. RPC
-- ---------------------------------------------------------------------
-- Lưu version cấu hình mới (nội dung đã được TS kiểm). Trả version mới.
create or replace function public.set_contest_scoring_config(
  p_contest_id uuid,
  p_admin_id uuid,
  p_config jsonb,
  p_reason text
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_current jsonb;
  v_version integer;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if p_config is null or jsonb_typeof(p_config) <> 'object' or jsonb_typeof(p_config -> 'rubric') <> 'array' then
    raise exception 'Invalid scoring config' using hint = 'invalid_input';
  end if;
  -- J11: từ lúc khung chấm bắt đầu, mỗi thay đổi phải có lý do.
  if v_contest.official_scoring_start is not null and now() >= v_contest.official_scoring_start and v_reason is null then
    raise exception 'A reason is required once scoring has started' using hint = 'reason_required';
  end if;

  select config into v_current from public.contest_scoring_configs
  where contest_id = p_contest_id and version = v_contest.scoring_config_version;
  if v_current is not null and (v_current -> 'rubric') is distinct from (p_config -> 'rubric') and exists (
    select 1 from public.contest_judge_scorecards
    where contest_id = p_contest_id and status <> 'invalidated'
  ) then
    raise exception 'Rubric cannot change after scoring has begun' using hint = 'rubric_locked';
  end if;

  select coalesce(max(version), 0) + 1 into v_version from public.contest_scoring_configs where contest_id = p_contest_id;
  insert into public.contest_scoring_configs (contest_id, version, previous_version, config, reason, created_by)
  values (p_contest_id, v_version, v_contest.scoring_config_version, p_config, v_reason, p_admin_id);
  update public.contests set scoring_config_version = v_version where id = p_contest_id;
  return v_version;
end;
$$;

revoke execute on function public.set_contest_scoring_config(uuid, uuid, jsonb, text) from public, anon, authenticated;
grant execute on function public.set_contest_scoring_config(uuid, uuid, jsonb, text) to service_role;

-- Giám khảo lưu nháp / chốt phiếu. p_scores = {"criterion_code": điểm, ...}.
create or replace function public.save_judge_scorecard(
  p_contest_id uuid,
  p_submission_id uuid,
  p_judge_id uuid,
  p_scores jsonb,
  p_note text,
  p_finalize boolean
) returns public.contest_judge_scorecards
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_rubric jsonb;
  v_card public.contest_judge_scorecards;
  v_before jsonb;
  v_key text;
  v_value jsonb;
  v_max numeric;
  v_total numeric := 0;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if not exists (
    select 1 from public.contest_judges where contest_id = p_contest_id and user_id = p_judge_id and removed_at is null
  ) then
    raise exception 'Not a judge of this contest' using hint = 'not_judge';
  end if;
  if v_contest.status not in ('submission_closed', 'community_voting', 'judging') then
    raise exception 'Judging is not open' using hint = 'judging_closed';
  end if;
  if not exists (
    select 1 from public.contest_submissions
    where id = p_submission_id and contest_id = p_contest_id and status in ('eligible', 'shortlisted')
  ) then
    raise exception 'Entry cannot be judged' using hint = 'entry_not_judgeable';
  end if;
  select config -> 'rubric' into v_rubric from public.contest_scoring_configs
  where contest_id = p_contest_id and version = v_contest.scoring_config_version;
  if v_rubric is null then
    raise exception 'Scoring config is missing' using hint = 'scoring_config_missing';
  end if;

  if p_scores is null or jsonb_typeof(p_scores) <> 'object' then
    raise exception 'Scores must be an object' using hint = 'invalid_scores';
  end if;
  for v_key, v_value in select key, value from jsonb_each(p_scores) loop
    select (r ->> 'max')::numeric into v_max from jsonb_array_elements(v_rubric) r where r ->> 'code' = v_key;
    if v_max is null or jsonb_typeof(v_value) <> 'number' or (v_value #>> '{}')::numeric < 0 or (v_value #>> '{}')::numeric > v_max then
      raise exception 'Invalid score for %', v_key using hint = 'invalid_scores';
    end if;
    v_total := v_total + round((v_value #>> '{}')::numeric, 2);
  end loop;
  if p_finalize and exists (
    select 1 from jsonb_array_elements(v_rubric) r where not (p_scores ? (r ->> 'code'))
  ) then
    raise exception 'Every criterion needs a score before finalizing' using hint = 'invalid_scores';
  end if;

  select * into v_card from public.contest_judge_scorecards
  where contest_id = p_contest_id and submission_id = p_submission_id and judge_id = p_judge_id and status <> 'invalidated'
  for update;
  if v_card.id is not null and v_card.status = 'finalized' then
    raise exception 'Scorecard is finalized' using hint = 'scorecard_finalized';
  end if;

  if v_card.id is null then
    insert into public.contest_judge_scorecards (contest_id, submission_id, judge_id, config_version)
    values (p_contest_id, p_submission_id, p_judge_id, v_contest.scoring_config_version)
    returning * into v_card;
  else
    select jsonb_build_object('status', v_card.status, 'total', v_card.total, 'note', v_card.note,
             'scores', coalesce((select jsonb_object_agg(criterion_code, score) from public.contest_judge_criterion_scores where scorecard_id = v_card.id), '{}'::jsonb))
      into v_before;
  end if;

  delete from public.contest_judge_criterion_scores where scorecard_id = v_card.id;
  insert into public.contest_judge_criterion_scores (scorecard_id, criterion_code, score)
  select v_card.id, key, round((value #>> '{}')::numeric, 2) from jsonb_each(p_scores);

  update public.contest_judge_scorecards
     set total = v_total,
         status = case when p_finalize then 'finalized' else 'draft' end,
         finalized_at = case when p_finalize then now() else null end,
         config_version = v_contest.scoring_config_version,
         note = nullif(btrim(coalesce(p_note, '')), ''),
         updated_at = now()
   where id = v_card.id
  returning * into v_card;

  insert into public.contest_judge_score_events (scorecard_id, contest_id, actor_id, action, before, after)
  values (v_card.id, p_contest_id, p_judge_id, case when p_finalize then 'finalize' else 'save_draft' end, v_before,
          jsonb_build_object('status', v_card.status, 'total', v_card.total, 'note', v_card.note, 'scores', p_scores));
  return v_card;
end;
$$;

revoke execute on function public.save_judge_scorecard(uuid, uuid, uuid, jsonb, text, boolean) from public, anon, authenticated;
grant execute on function public.save_judge_scorecard(uuid, uuid, uuid, jsonb, text, boolean) to service_role;

-- Admin mở lại (finalized → draft, giám khảo sửa tiếp) hoặc huỷ phiếu. Luôn kèm lý do.
create or replace function public.review_judge_scorecard(
  p_scorecard_id uuid,
  p_admin_id uuid,
  p_action text,          -- 'reopen' | 'invalidate'
  p_reason text
) returns public.contest_judge_scorecards
language plpgsql
security definer
set search_path = public
as $$
declare
  v_card public.contest_judge_scorecards;
  v_before jsonb;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  if p_action is null or p_action not in ('reopen', 'invalidate') then
    raise exception 'Invalid action %', p_action using hint = 'invalid_input';
  end if;
  if v_reason is null then
    raise exception 'A reason is required' using hint = 'reason_required';
  end if;
  select * into v_card from public.contest_judge_scorecards where id = p_scorecard_id for update;
  if not found then
    raise exception 'Scorecard % not found', p_scorecard_id using hint = 'scorecard_not_found';
  end if;
  if (p_action = 'reopen' and v_card.status <> 'finalized') or (p_action = 'invalidate' and v_card.status = 'invalidated') then
    raise exception 'Scorecard cannot % from %', p_action, v_card.status using hint = 'invalid_status_transition';
  end if;
  v_before := jsonb_build_object('status', v_card.status, 'total', v_card.total);

  update public.contest_judge_scorecards
     set status = case when p_action = 'reopen' then 'draft' else 'invalidated' end,
         finalized_at = null,
         invalidated_at = case when p_action = 'invalidate' then now() else null end,
         invalidated_by = case when p_action = 'invalidate' then p_admin_id else null end,
         invalidated_reason = case when p_action = 'invalidate' then v_reason else null end,
         updated_at = now()
   where id = p_scorecard_id
  returning * into v_card;

  insert into public.contest_judge_score_events (scorecard_id, contest_id, actor_id, action, before, after, reason)
  values (v_card.id, v_card.contest_id, p_admin_id, p_action, v_before,
          jsonb_build_object('status', v_card.status, 'total', v_card.total), v_reason);
  return v_card;
end;
$$;

revoke execute on function public.review_judge_scorecard(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.review_judge_scorecard(uuid, uuid, text, text) to service_role;

-- --- Contest Engine Slice 2.6a: số liệu chấm chung cuộc trong khung chấm +
-- lượt tính / snapshot mọi tầng. Engine tính điểm ở
-- src/lib/contests/final-scoring/engine.ts. Xem migrations/archive/20260926_add_final_scoring.sql. ---

create or replace function public.get_contest_scoring_metrics(p_contest_id uuid)
returns table (
  submission_id uuid,
  submitted_at timestamptz,
  has_snapshot boolean,
  valid_readers integer,
  reader_depths double precision[],
  returning_readers integer,
  engaged_readers integer,
  valid_votes integer,
  judge_totals numeric[],
  active_judges integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_contest public.contests;
  v_cfg jsonb;
  v_start timestamptz;
  v_end timestamptz;
  v_ratio numeric;
  v_min_seconds numeric;
  v_wpm numeric;
  v_max_wpm numeric;
  v_gap interval;
  v_min_active numeric;
  v_actions text[];
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.official_scoring_start is null then
    raise exception 'Official scoring window is not set' using hint = 'scoring_window_missing';
  end if;
  select config into v_cfg from public.contest_scoring_configs
  where contest_id = p_contest_id and version = v_contest.scoring_config_version;
  if v_cfg is null then
    raise exception 'Scoring config is missing' using hint = 'scoring_config_missing';
  end if;

  v_start := v_contest.official_scoring_start;
  v_end := v_contest.official_scoring_end;
  v_ratio := (v_cfg #>> '{valid_reader,meaningful_read_ratio}')::numeric;
  v_min_seconds := (v_cfg #>> '{valid_reader,meaningful_read_min_seconds}')::numeric;
  v_wpm := (v_cfg #>> '{valid_reader,reading_words_per_minute}')::numeric;
  v_max_wpm := (v_cfg #>> '{reading_depth,max_words_per_minute}')::numeric;
  v_gap := make_interval(mins => (v_cfg #>> '{return_visit,min_gap_minutes}')::integer);
  v_min_active := (v_cfg #>> '{return_visit,min_active_seconds}')::numeric;
  v_actions := array(select jsonb_array_elements_text(v_cfg -> 'engagement_actions'));

  return query
  with entries as (
    select s.id as sub_id, s.book_id, s.author_id, s.submitted_at as sub_at,
           snap.id as snap_id, snap.total_words
    from public.contest_submissions s
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    left join public.contest_submission_snapshots snap on snap.submission_id = s.id and snap.reason = 'submission_closed'
    where s.contest_id = p_contest_id and s.status in ('eligible', 'shortlisted')
  ),
  snap_ch as (
    select e.sub_id, sc.chapter_id, sc.word_count
    from entries e
    join public.contest_submission_snapshot_chapters sc on sc.snapshot_id = e.snap_id
    where sc.chapter_id is not null
  ),
  fraud as (
    select f.user_id as f_user, f.submission_id as f_sub
    from public.contest_fraud_signals f
    where f.contest_id = p_contest_id and f.status = 'confirmed' and f.user_id is not null
  ),
  sess as (
    select e.sub_id, rs.user_id as uid, rs.chapter_id as ch_id, rs.active_seconds as act,
           rs.start_time as st, rs.end_time as en, coalesce(rs.words_reached, 0) as reached, rs.id as sid
    from entries e
    join public.reading_sessions rs on rs.book_id = e.book_id
    where rs.start_time >= v_start and rs.start_time < v_end
      and rs.user_id <> e.author_id
      and rs.active_seconds > 0
      and not exists (select 1 from fraud f where f.f_user = rs.user_id and (f.f_sub is null or f.f_sub = e.sub_id))
  ),
  per_chapter as (
    select s.sub_id, s.uid, s.ch_id, sum(s.act) as act, max(s.reached) as reached, sc.word_count as words
    from sess s
    join snap_ch sc on sc.sub_id = s.sub_id and sc.chapter_id = s.ch_id
    group by s.sub_id, s.uid, s.ch_id, sc.word_count
  ),
  valid as (
    select distinct pc.sub_id, pc.uid
    from per_chapter pc
    where pc.act >= greatest(v_min_seconds, ceil(v_ratio * pc.words * 60.0 / v_wpm))
  ),
  depth as (
    select v.sub_id, v.uid,
           least(1.0, coalesce(
             sum(least(pc.reached::numeric, pc.act * v_max_wpm / 60.0, pc.words::numeric)) / nullif(max(e.total_words), 0),
             0)) as d
    from valid v
    join per_chapter pc on pc.sub_id = v.sub_id and pc.uid = v.uid
    join entries e on e.sub_id = v.sub_id
    group by v.sub_id, v.uid
  ),
  ordered as (
    select s.sub_id, s.uid, s.act, s.st, s.sid,
           case when lag(s.en) over w is null or s.st - lag(s.en) over w >= v_gap then 1 else 0 end as new_visit
    from sess s
    join valid v on v.sub_id = s.sub_id and v.uid = s.uid
    window w as (partition by s.sub_id, s.uid order by s.st, s.sid)
  ),
  visits as (
    select o.sub_id, o.uid, o.act,
           sum(o.new_visit) over (partition by o.sub_id, o.uid order by o.st, o.sid rows between unbounded preceding and current row) as visit_no
    from ordered o
  ),
  returners as (
    select x.sub_id, x.uid
    from (select vi.sub_id, vi.uid, vi.visit_no, sum(vi.act) as act from visits vi group by vi.sub_id, vi.uid, vi.visit_no) x
    where x.act >= v_min_active
    group by x.sub_id, x.uid
    having count(*) >= 2
  ),
  book_chapters as (
    select e.sub_id, ch.id as ch_id from entries e join public.chapters ch on ch.book_id = e.book_id
  ),
  actions as (
    select bc.sub_id, ac.user_id as uid
    from public.anchored_comments ac join book_chapters bc on bc.ch_id = ac.chapter_id
    where 'comment' = any(v_actions) and ac.created_at >= v_start and ac.created_at < v_end
    union
    select bc.sub_id, cv.user_id
    from public.chapter_votes cv join book_chapters bc on bc.ch_id = cv.chapter_id
    where 'chapter_vote' = any(v_actions) and cv.created_at >= v_start and cv.created_at < v_end
    union
    select bc.sub_id, tv.user_id
    from public.character_trope_votes tv join book_chapters bc on bc.ch_id = tv.chapter_id
    where 'character_vote' = any(v_actions) and tv.created_at >= v_start and tv.created_at < v_end
    union
    select e.sub_id, rl.user_id
    from public.reading_list_items li
    join public.reading_lists rl on rl.id = li.list_id
    join entries e on e.book_id = li.book_id
    where 'reading_list' = any(v_actions) and li.added_at >= v_start and li.added_at < v_end
    union
    select e.sub_id, fo.follower_id
    from public.author_follows fo join entries e on e.author_id = fo.author_id
    where 'author_follow' = any(v_actions) and fo.created_at >= v_start and fo.created_at < v_end
  ),
  engaged as (
    select distinct a.sub_id, a.uid from actions a join valid v on v.sub_id = a.sub_id and v.uid = a.uid
  ),
  votes as (
    select cv.submission_id as sub_id, count(*)::integer as n
    from public.contest_votes cv
    join valid v on v.sub_id = cv.submission_id and v.uid = cv.user_id
    where cv.contest_id = p_contest_id and cv.created_at >= v_start and cv.created_at < v_end
    group by cv.submission_id
  ),
  judges as (
    select j.user_id as jid from public.contest_judges j where j.contest_id = p_contest_id and j.removed_at is null
  ),
  judge_cards as (
    select c.submission_id as sub_id, array_agg(c.total order by c.judge_id) as totals
    from public.contest_judge_scorecards c
    join judges j on j.jid = c.judge_id
    where c.contest_id = p_contest_id and c.status = 'finalized'
    group by c.submission_id
  )
  select e.sub_id,
         e.sub_at,
         e.snap_id is not null,
         (select count(*) from valid v where v.sub_id = e.sub_id)::integer,
         coalesce((select array_agg(d.d::double precision order by d.uid) from depth d where d.sub_id = e.sub_id), '{}'::double precision[]),
         (select count(*) from returners r where r.sub_id = e.sub_id)::integer,
         (select count(*) from engaged g where g.sub_id = e.sub_id)::integer,
         coalesce((select vo.n from votes vo where vo.sub_id = e.sub_id), 0),
         coalesce(jc.totals, '{}'::numeric[]),
         (select count(*) from judges)::integer
  from entries e
  left join judge_cards jc on jc.sub_id = e.sub_id
  order by e.sub_at, e.sub_id;
end;
$$;

revoke execute on function public.get_contest_scoring_metrics(uuid) from public, anon, authenticated;
grant execute on function public.get_contest_scoring_metrics(uuid) to service_role;

-- ---------------------------------------------------------------------
-- Lượt tính + snapshot (mọi tầng — J3 mục 16)
-- ---------------------------------------------------------------------
create table if not exists public.contest_score_runs (
  id uuid primary key default gen_random_uuid(),
  contest_id uuid not null references public.contests (id) on delete cascade,
  config_version integer not null,
  kind text not null check (kind in ('preview', 'final')),
  window_start timestamptz not null,
  window_end timestamptz not null,
  -- sha256 của (config + số liệu thô): cùng digest + cùng version → cùng kết quả.
  input_digest text not null,
  flags jsonb not null default '[]'::jsonb check (jsonb_typeof(flags) = 'array'),
  computed_by uuid not null references auth.users (id),
  computed_at timestamptz not null default now(),
  -- Slice 2.6b: công bố / thay thế.
  published_at timestamptz,
  published_by uuid references auth.users (id),
  superseded_at timestamptz,
  publish_reason text,
  constraint contest_score_runs_config_fk foreign key (contest_id, config_version)
    references public.contest_scoring_configs (contest_id, version)
);

create index if not exists contest_score_runs_contest_idx on public.contest_score_runs (contest_id, computed_at desc);

create table if not exists public.contest_score_snapshots (
  run_id uuid not null references public.contest_score_runs (id) on delete cascade,
  submission_id uuid not null,
  rank integer not null check (rank > 0),
  tied boolean not null default false,
  submitted_at timestamptz not null,
  -- Reader
  valid_readers integer not null,
  reader_transformed numeric not null,
  reader_score numeric not null,
  -- Reading quality
  reader_depth_count integer not null,
  aggregated_depth numeric not null,
  adjusted_depth numeric not null,
  depth_score numeric not null,
  returning_readers integer not null,
  raw_return_rate numeric not null,
  adjusted_return_rate numeric not null,
  return_score numeric not null,
  reading_quality_score numeric not null,
  -- Engagement
  engaged_readers integer not null,
  raw_engagement_rate numeric not null,
  adjusted_engagement_rate numeric not null,
  engagement_score numeric not null,
  -- Vote
  valid_votes integer not null,
  raw_vote_rate numeric not null,
  adjusted_vote_rate numeric not null,
  vote_score numeric not null,
  -- Judge + tổng
  judge_count integer not null,
  judge_score numeric,
  system_score numeric not null,
  final_score numeric not null,
  -- Đề xuất giải [{code, name, kind: main | special}] — admin xác nhận ở Slice 2.6b.
  awards jsonb not null default '[]'::jsonb check (jsonb_typeof(awards) = 'array'),
  primary key (run_id, submission_id)
);

alter table public.contest_score_runs enable row level security;
alter table public.contest_score_snapshots enable row level security;
revoke all on public.contest_score_runs, public.contest_score_snapshots from anon, authenticated;

-- Lượt tính / snapshot bất biến (chỉ cột công bố của run được đổi — Slice 2.6b).
create or replace function public.contest_score_snapshots_immutable()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Score snapshots are immutable' using hint = 'score_run_immutable';
end;
$$;

drop trigger if exists contest_score_snapshots_immutable on public.contest_score_snapshots;
create trigger contest_score_snapshots_immutable
  before update or delete on public.contest_score_snapshots
  for each row execute function public.contest_score_snapshots_immutable();

-- p_run: { kind, config_version, input_digest, flags: [...], rows: [ {...cột snapshot} ] }
create or replace function public.save_contest_score_run(
  p_contest_id uuid,
  p_admin_id uuid,
  p_run jsonb
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_kind text := p_run ->> 'kind';
  v_version integer := (p_run ->> 'config_version')::integer;
  v_run uuid;
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.official_scoring_start is null then
    raise exception 'Official scoring window is not set' using hint = 'scoring_window_missing';
  end if;
  if v_kind is null or v_kind not in ('preview', 'final') then
    raise exception 'Invalid run kind' using hint = 'invalid_input';
  end if;
  -- J3 mục 15: dữ liệu thật chỉ tính bằng version đang áp dụng.
  if v_version is distinct from v_contest.scoring_config_version then
    raise exception 'Runs must use the active scoring config version' using hint = 'score_run_stale';
  end if;
  if now() < v_contest.official_scoring_start then
    raise exception 'Scoring window has not started' using hint = 'scoring_not_started';
  end if;
  if v_kind = 'final' and now() < v_contest.official_scoring_end then
    raise exception 'Final runs need the scoring window to be over' using hint = 'scoring_not_finished';
  end if;

  insert into public.contest_score_runs (contest_id, config_version, kind, window_start, window_end, input_digest, flags, computed_by)
  values (p_contest_id, v_version, v_kind, v_contest.official_scoring_start, v_contest.official_scoring_end,
          p_run ->> 'input_digest', coalesce(p_run -> 'flags', '[]'::jsonb), p_admin_id)
  returning id into v_run;

  insert into public.contest_score_snapshots
  select v_run, r.*
  from jsonb_to_recordset(coalesce(p_run -> 'rows', '[]'::jsonb)) as r (
    submission_id uuid, rank integer, tied boolean, submitted_at timestamptz,
    valid_readers integer, reader_transformed numeric, reader_score numeric,
    reader_depth_count integer, aggregated_depth numeric, adjusted_depth numeric, depth_score numeric,
    returning_readers integer, raw_return_rate numeric, adjusted_return_rate numeric, return_score numeric,
    reading_quality_score numeric,
    engaged_readers integer, raw_engagement_rate numeric, adjusted_engagement_rate numeric, engagement_score numeric,
    valid_votes integer, raw_vote_rate numeric, adjusted_vote_rate numeric, vote_score numeric,
    judge_count integer, judge_score numeric, system_score numeric, final_score numeric,
    awards jsonb
  );
  -- Mọi dòng phải thuộc cuộc thi này.
  if exists (
    select 1 from public.contest_score_snapshots ss
    where ss.run_id = v_run and not exists (
      select 1 from public.contest_submissions s where s.id = ss.submission_id and s.contest_id = p_contest_id)
  ) then
    raise exception 'Snapshot rows must belong to the contest' using hint = 'invalid_input';
  end if;
  return v_run;
end;
$$;

revoke execute on function public.save_contest_score_run(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.save_contest_score_run(uuid, uuid, jsonb) to service_role;

-- --- Contest Engine Slice 2.6b: công bố lượt tính chung cuộc (1 lượt đang công
-- bố / cuộc thi; thay thế cần lý do, lượt cũ giữ lại). Xem
-- migrations/archive/20260926_add_score_run_publish.sql. ---

create unique index if not exists contest_score_runs_one_published
  on public.contest_score_runs (contest_id) where published_at is not null and superseded_at is null;

create or replace function public.contest_score_runs_guard_update()
returns trigger
language plpgsql
as $$
begin
  if new.contest_id is distinct from old.contest_id or new.config_version is distinct from old.config_version
     or new.kind is distinct from old.kind or new.window_start is distinct from old.window_start
     or new.window_end is distinct from old.window_end or new.input_digest is distinct from old.input_digest
     or new.flags is distinct from old.flags or new.computed_by is distinct from old.computed_by
     or new.computed_at is distinct from old.computed_at then
    raise exception 'Score runs are immutable' using hint = 'score_run_immutable';
  end if;
  return new;
end;
$$;

drop trigger if exists contest_score_runs_guard_update on public.contest_score_runs;
create trigger contest_score_runs_guard_update
  before update on public.contest_score_runs
  for each row execute function public.contest_score_runs_guard_update();

create or replace function public.publish_contest_score_run(
  p_run_id uuid,
  p_admin_id uuid,
  p_reason text
) returns public.contest_score_runs
language plpgsql
security definer
set search_path = public
as $$
declare
  v_run public.contest_score_runs;
  v_contest public.contests;
  v_current uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not exists (select 1 from public.profiles where id = p_admin_id and role in ('admin', 'super_admin')) then
    raise exception 'Actor is not an admin' using hint = 'not_admin';
  end if;
  select * into v_run from public.contest_score_runs where id = p_run_id for update;
  if not found then
    raise exception 'Score run % not found', p_run_id using hint = 'score_run_not_found';
  end if;
  select * into v_contest from public.contests where id = v_run.contest_id for update;
  if v_run.kind <> 'final' then
    raise exception 'Only final runs can be published' using hint = 'score_run_not_final';
  end if;
  if v_run.superseded_at is not null or v_run.published_at is not null then
    raise exception 'Run was already published' using hint = 'invalid_status_transition';
  end if;
  if v_run.config_version is distinct from v_contest.scoring_config_version then
    raise exception 'Run uses an old scoring config version' using hint = 'score_run_stale';
  end if;

  select id into v_current from public.contest_score_runs
  where contest_id = v_run.contest_id and published_at is not null and superseded_at is null
  for update;
  if v_current is not null then
    if v_reason is null then
      raise exception 'A reason is required to replace published results' using hint = 'reason_required';
    end if;
    update public.contest_score_runs set superseded_at = now() where id = v_current;
  end if;

  update public.contest_score_runs
     set published_at = now(), published_by = p_admin_id, publish_reason = v_reason
   where id = p_run_id
  returning * into v_run;
  return v_run;
end;
$$;

revoke execute on function public.publish_contest_score_run(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.publish_contest_score_run(uuid, uuid, text) to service_role;

-- --- Contest Engine Phase 3, Slice 3.1: nhiệm vụ sự kiện cuộc thi (1 ô sự kiện
-- / ngày, ghi tiến độ nhận biết cuộc thi, mẫu seed). reset_quest_pool_slot đã
-- sửa tại chỗ ở phần 10 (từ chối ô / mẫu sự kiện). Xem
-- migrations/archive/20260927_add_contest_quests.sql. ---

-- ---------------------------------------------------------------------
-- 1. Cột mới
-- ---------------------------------------------------------------------
alter table public.task_templates
  add column if not exists quest_pool text not null default 'general',
  add column if not exists contest_action text;

do $$ begin
  alter table public.task_templates add constraint task_templates_quest_pool_check
    check (quest_pool in ('general', 'contest'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.task_templates add constraint task_templates_contest_action_check
    check (contest_action is null or contest_action in ('read_entry_chapter', 'read_hidden_gem', 'comment_entry', 'save_entry', 'vote_entry'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.task_templates add constraint task_templates_contest_action_consistent
    check ((quest_pool = 'contest') = (contest_action is not null));
exception when duplicate_object then null; end $$;

alter table public.user_quest_pool
  add column if not exists slot_kind text not null default 'general',
  add column if not exists contest_id uuid references public.contests (id) on delete cascade,
  add column if not exists reroll_count integer not null default 0;

do $$ begin
  alter table public.user_quest_pool add constraint user_quest_pool_slot_kind_check
    check (slot_kind in ('general', 'event') and reroll_count >= 0);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.user_quest_pool add constraint user_quest_pool_event_contest
    check ((slot_kind = 'event') = (contest_id is not null));
exception when duplicate_object then null; end $$;

create unique index if not exists user_quest_pool_one_event_per_day
  on public.user_quest_pool (user_id, pool_date) where slot_kind = 'event';

-- ---------------------------------------------------------------------
-- 3. Ô sự kiện
-- ---------------------------------------------------------------------
-- Mẫu sự kiện có dùng được cho cuộc thi lúc này không (bình chọn chỉ trong khung bình chọn).
create or replace function public.contest_quest_available(p_template public.task_templates, p_contest public.contests)
returns boolean
language sql
stable
as $$
  select p_template.active and p_template.quest_pool = 'contest'
     and p_contest.status in ('submission_open', 'community_voting')
     and (p_template.contest_action <> 'vote_entry' or (
           p_contest.status in ('submission_open', 'community_voting') and p_contest.voting_start is not null and p_contest.voting_end is not null
           and now() >= p_contest.voting_start and now() < p_contest.voting_end));
$$;

-- Thêm ô sự kiện cho ngày (idempotent: đã có thì trả ô đang có). TS chọn cuộc thi (K4) + mẫu.
create or replace function public.add_event_quest_slot(
  p_user_id uuid,
  p_pool_date date,
  p_template_id uuid,
  p_contest_id uuid
) returns public.user_quest_pool
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.user_quest_pool;
  v_template public.task_templates;
  v_contest public.contests;
  v_index integer;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || p_pool_date::text, 0));
  select * into v_row from public.user_quest_pool where user_id = p_user_id and pool_date = p_pool_date and slot_kind = 'event';
  if v_row.id is not null then
    return v_row;
  end if;

  select * into v_template from public.task_templates where id = p_template_id;
  select * into v_contest from public.contests where id = p_contest_id;
  if v_template.id is null or v_contest.id is null or not public.contest_quest_available(v_template, v_contest) then
    raise exception 'Event quest is not available' using hint = 'quest_not_available';
  end if;

  select coalesce(max(slot_index), -1) + 1 into v_index from public.user_quest_pool where user_id = p_user_id and pool_date = p_pool_date;
  insert into public.user_quest_pool (user_id, pool_date, task_template_id, slot_index, slot_kind, contest_id)
  values (p_user_id, p_pool_date, p_template_id, v_index, 'event', p_contest_id)
  returning * into v_row;
  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, p_template_id, p_pool_date)
  on conflict (user_id, template_id, task_date) do nothing;
  return v_row;
end;
$$;

revoke execute on function public.add_event_quest_slot(uuid, date, uuid, uuid) from public, anon, authenticated;
grant execute on function public.add_event_quest_slot(uuid, date, uuid, uuid) to service_role;

-- Đổi nhiệm vụ sự kiện (K3: tối đa p_max_rerolls lần/ngày, tách khỏi ngân sách chung). Giữ nguyên cuộc thi.
create or replace function public.reset_event_quest_slot(
  p_user_id uuid,
  p_pool_date date,
  p_replacement_template_id uuid,
  p_max_rerolls integer
) returns public.user_quest_pool
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.user_quest_pool;
  v_template public.task_templates;
  v_contest public.contests;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || p_pool_date::text, 0));
  select * into v_row from public.user_quest_pool
  where user_id = p_user_id and pool_date = p_pool_date and slot_kind = 'event' for update;
  if v_row.id is null then
    raise exception 'No event quest today' using hint = 'quest_not_available';
  end if;
  if v_row.reroll_count >= p_max_rerolls then
    raise exception 'Event quest reroll limit reached' using hint = 'event_reroll_limit';
  end if;
  if exists (
    select 1 from public.user_daily_tasks
    where user_id = p_user_id and template_id = v_row.task_template_id and task_date = p_pool_date and completed
  ) then
    raise exception 'Cannot reset a completed quest' using hint = 'event_reroll_limit';
  end if;
  select * into v_template from public.task_templates where id = p_replacement_template_id;
  select * into v_contest from public.contests where id = v_row.contest_id;
  if v_template.id is null or v_template.id = v_row.task_template_id or not public.contest_quest_available(v_template, v_contest) then
    raise exception 'Replacement event quest is not available' using hint = 'quest_not_available';
  end if;

  update public.user_quest_pool
     set task_template_id = p_replacement_template_id, reroll_count = reroll_count + 1
   where id = v_row.id
  returning * into v_row;
  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, p_replacement_template_id, p_pool_date)
  on conflict (user_id, template_id, task_date) do nothing;
  return v_row;
end;
$$;

revoke execute on function public.reset_event_quest_slot(uuid, date, uuid, integer) from public, anon, authenticated;
grant execute on function public.reset_event_quest_slot(uuid, date, uuid, integer) to service_role;

-- ---------------------------------------------------------------------
-- 4. Ghi tiến độ nhiệm vụ sự kiện
-- ---------------------------------------------------------------------
-- p_event: 'chapter_completed' | 'comment' | 'reading_list_add' | 'vote'.
-- Trả true nếu tiến độ nhiệm vụ sự kiện hôm nay tăng.
-- Slice 3.2 (migrations/archive/20260927_add_contest_passport.sql): ghi Passport trước nhiệm vụ sự kiện.
create or replace function public.record_contest_activity(
  p_user_id uuid,
  p_event text,
  p_book_id uuid,
  p_chapter_id uuid default null
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_slot public.user_quest_pool;
  v_template public.task_templates;
  v_contest public.contests;
  v_entry record;
  v_sub uuid;
  v_author uuid;
  v_words integer;
  v_active integer;
  v_updated integer;
  v_meaningful boolean;
begin
  -- Thời gian đọc thật của chương (dùng chung cho Passport + nhiệm vụ).
  if p_event = 'chapter_completed' then
    select public.contest_word_count(ch.content) into v_words
    from public.chapters ch
    where ch.id = p_chapter_id and ch.book_id = p_book_id and ch.published and ch.removed_at is null;
    if v_words is null then
      return false;
    end if;
    select coalesce(sum(rs.active_seconds), 0)::integer into v_active
    from public.reading_sessions rs where rs.user_id = p_user_id and rs.chapter_id = p_chapter_id;
  end if;

  -- ===== Passport (Slice 3.2): mọi cuộc thi trong mùa có bài này =====
  for v_entry in
    select s.id as sub_id, s.author_id, c.*
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    where s.book_id = p_book_id and s.status in ('eligible', 'shortlisted')
      and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging')
      and s.author_id <> p_user_id
  loop
    if p_event = 'chapter_completed' then
      v_meaningful := v_active >= greatest(
        coalesce((v_entry.scoring_config ->> 'meaningful_read_min_seconds')::numeric, 30),
        ceil(coalesce((v_entry.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4) * v_words * 60.0
             / coalesce((v_entry.scoring_config ->> 'reading_words_per_minute')::numeric, 250)));
      if v_meaningful then
        insert into public.contest_passport_reads (user_id, contest_id, submission_id, chapter_id, read_day, hidden_gem)
        values (p_user_id, v_entry.id, v_entry.sub_id, p_chapter_id, (now() at time zone 'Asia/Ho_Chi_Minh')::date,
          coalesce((select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = v_entry.sub_id), 0)
            < coalesce((v_entry.scoring_config ->> 'hidden_gem_max_readers')::integer, 100)
          or p_book_id not in (
            select s2.book_id from public.contest_submissions s2
            join public.books b2 on b2.id = s2.book_id and b2.published and b2.deleted_at is null
            where s2.contest_id = v_entry.id and s2.status in ('eligible', 'shortlisted')
            order by b2.view_count desc, s2.submitted_at asc, s2.id asc
            limit 10))
        on conflict (user_id, contest_id, chapter_id, read_day) do nothing;
      end if;
    end if;
    perform public.contest_passport_state(p_user_id, v_entry.id, true);
  end loop;

  -- ===== Nhiệm vụ sự kiện (Slice 3.1) =====
  select * into v_slot from public.user_quest_pool
  where user_id = p_user_id and pool_date = current_date and slot_kind = 'event';
  if v_slot.id is null then
    return false;
  end if;
  select * into v_template from public.task_templates where id = v_slot.task_template_id;
  if not (
    (p_event = 'chapter_completed' and v_template.contest_action in ('read_entry_chapter', 'read_hidden_gem'))
    or (p_event = 'comment' and v_template.contest_action = 'comment_entry')
    or (p_event = 'reading_list_add' and v_template.contest_action = 'save_entry')
    or (p_event = 'vote' and v_template.contest_action = 'vote_entry')
  ) then
    return false;
  end if;

  select * into v_contest from public.contests where id = v_slot.contest_id;
  select s.id, s.author_id into v_sub, v_author
  from public.contest_submissions s
  join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
  where s.contest_id = v_slot.contest_id and s.book_id = p_book_id and s.status in ('eligible', 'shortlisted');
  if v_sub is null or v_author = p_user_id then
    return false;
  end if;

  if p_event = 'chapter_completed' then
    -- K7: tới cuối chương VÀ thời gian đọc thật ≥ ngưỡng đọc thật của cuộc thi.
    if v_active < greatest(
      coalesce((v_contest.scoring_config ->> 'meaningful_read_min_seconds')::numeric, 30),
      ceil(coalesce((v_contest.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4) * v_words * 60.0
           / coalesce((v_contest.scoring_config ->> 'reading_words_per_minute')::numeric, 250))) then
      return false;
    end if;
    if v_template.contest_action = 'read_hidden_gem' and not (
      coalesce((select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = v_sub), 0)
        < coalesce((v_contest.scoring_config ->> 'hidden_gem_max_readers')::integer, 100)
      or p_book_id not in (
        select s.book_id from public.contest_submissions s
        join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
        where s.contest_id = v_slot.contest_id and s.status in ('eligible', 'shortlisted')
        order by b.view_count desc, s.submitted_at asc, s.id asc
        limit 10)
    ) then
      return false;
    end if;
  end if;

  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, v_template.id, v_slot.pool_date)
  on conflict (user_id, template_id, task_date) do nothing;
  update public.user_daily_tasks
     set progress = least(progress + 1, v_template.target_count),
         completed = (progress + 1) >= v_template.target_count
   where user_id = p_user_id and template_id = v_template.id and task_date = v_slot.pool_date and not completed;
  get diagnostics v_updated = row_count;
  return v_updated > 0;
end;
$$;

revoke execute on function public.record_contest_activity(uuid, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.record_contest_activity(uuid, text, uuid, uuid) to service_role;

-- ---------------------------------------------------------------------
-- 5. Mẫu nhiệm vụ sự kiện (K1, K2 — admin chỉnh thưởng / thêm mẫu sau)
-- ---------------------------------------------------------------------
insert into public.task_templates (code, title, description, for_role, quest_type, target_count, reward_tokens, active, quest_pool, contest_action)
values
  ('contest_read_entry_chapter', 'Đọc 1 chương bài dự thi', 'Đọc hết 1 chương của một tác phẩm đang dự thi — đọc thật, không lướt.', null, null, 1, 10, true, 'contest', 'read_entry_chapter'),
  ('contest_read_hidden_gem', 'Tìm viên ngọc ẩn', 'Đọc hết 1 chương của một tác phẩm dự thi còn ít người đọc (hàng "Viên ngọc ẩn").', null, null, 1, 12, true, 'contest', 'read_hidden_gem'),
  ('contest_comment_entry', 'Góp ý cho bài dự thi', 'Để lại 1 bình luận ở một tác phẩm đang dự thi.', null, null, 1, 8, true, 'contest', 'comment_entry'),
  ('contest_save_entry', 'Lưu bài dự thi', 'Thêm 1 tác phẩm dự thi vào danh sách đọc của bạn.', null, null, 1, 6, true, 'contest', 'save_entry'),
  ('contest_vote_entry', 'Bình chọn cho bài đã đọc', 'Bình chọn cho 1 tác phẩm dự thi bạn đã đọc hết ít nhất 1 chương.', null, null, 1, 8, true, 'contest', 'vote_entry')
on conflict (code) do nothing;

-- --- Contest Engine Phase 3, Slice 3.2: Contest Passport (7 cột mốc / cuộc
-- thi, huy hiệu "Người đi hết mùa thi"). record_contest_activity đã sửa tại
-- chỗ ở khối Slice 3.1. Xem migrations/archive/20260927_add_contest_passport.sql. ---

create table if not exists public.contest_passport_reads (
  user_id uuid not null references auth.users (id) on delete cascade,
  contest_id uuid not null,
  submission_id uuid not null,
  chapter_id uuid not null references public.chapters (id) on delete cascade,
  read_day date not null,           -- ngày theo giờ Việt Nam
  hidden_gem boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (user_id, contest_id, chapter_id, read_day),
  constraint contest_passport_reads_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete cascade
);

create index if not exists contest_passport_reads_contest_user_idx on public.contest_passport_reads (contest_id, user_id);

create table if not exists public.contest_passports (
  user_id uuid not null references auth.users (id) on delete cascade,
  contest_id uuid not null references public.contests (id) on delete cascade,
  completed_at timestamptz not null default now(),
  primary key (user_id, contest_id)
);

alter table public.contest_passport_reads enable row level security;
alter table public.contest_passports enable row level security;
revoke all on public.contest_passport_reads, public.contest_passports from anon, authenticated;

-- Trạng thái Passport của 1 người ở 1 cuộc thi: { milestones: [{code, progress, target}], completed_at }.
-- p_record_completion = true: đủ mốc thì ghi huy hiệu (chỉ trong mùa thi).
create or replace function public.contest_passport_state(p_user_id uuid, p_contest_id uuid, p_record_completion boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_read_entries integer;
  v_authors integer;
  v_finished integer;
  v_gems integer;
  v_comments integer;
  v_votes integer;
  v_days integer;
  v_milestones jsonb;
  v_done boolean;
  v_completed timestamptz;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;

  select count(distinct r.submission_id), count(distinct s.author_id), count(distinct r.read_day),
         count(distinct r.submission_id) filter (where r.hidden_gem)
    into v_read_entries, v_authors, v_days, v_gems
  from public.contest_passport_reads r
  join public.contest_submissions s on s.id = r.submission_id
  where r.user_id = p_user_id and r.contest_id = p_contest_id;

  select count(*) into v_finished
  from (
    select r.submission_id
    from public.contest_passport_reads r
    join public.contest_submissions s on s.id = r.submission_id
    join public.chapters ch on ch.id = r.chapter_id and ch.book_id = s.book_id and ch.published and ch.removed_at is null
    where r.user_id = p_user_id and r.contest_id = p_contest_id
    group by r.submission_id, s.book_id
    having count(distinct r.chapter_id) >= (
      select count(*) from public.chapters c2 where c2.book_id = s.book_id and c2.published and c2.removed_at is null)
  ) x;

  select count(*) into v_comments
  from public.anchored_comments ac
  join public.chapters ch on ch.id = ac.chapter_id
  join public.contest_submissions s on s.book_id = ch.book_id and s.contest_id = p_contest_id and s.status in ('eligible', 'shortlisted')
  where ac.user_id = p_user_id and ac.user_id <> s.author_id and ac.created_at >= v_contest.submission_start;

  select count(*) into v_votes
  from public.contest_votes v
  join public.contest_submissions s on s.id = v.submission_id and s.status in ('eligible', 'shortlisted')
  where v.user_id = p_user_id and v.contest_id = p_contest_id;

  v_milestones := jsonb_build_array(
    jsonb_build_object('code', 'read_entry', 'progress', least(v_read_entries, 1), 'target', 1),
    jsonb_build_object('code', 'read_3_authors', 'progress', least(v_authors, 3), 'target', 3),
    jsonb_build_object('code', 'finish_entry', 'progress', least(v_finished, 1), 'target', 1),
    jsonb_build_object('code', 'hidden_gem', 'progress', least(v_gems, 1), 'target', 1),
    jsonb_build_object('code', 'comment_entry', 'progress', least(v_comments, 1), 'target', 1),
    jsonb_build_object('code', 'vote_3', 'progress', least(v_votes, 3), 'target', 3),
    jsonb_build_object('code', 'return_3_days', 'progress', least(v_days, 3), 'target', 3)
  );
  v_done := not exists (
    select 1 from jsonb_array_elements(v_milestones) m where (m ->> 'progress')::integer < (m ->> 'target')::integer);

  if v_done and p_record_completion
     and v_contest.status in ('submission_open', 'submission_closed', 'community_voting', 'judging') then
    insert into public.contest_passports (user_id, contest_id) values (p_user_id, p_contest_id)
    on conflict (user_id, contest_id) do nothing;
  end if;
  select completed_at into v_completed from public.contest_passports where user_id = p_user_id and contest_id = p_contest_id;

  return jsonb_build_object('milestones', v_milestones, 'completed_at', v_completed);
end;
$$;

revoke execute on function public.contest_passport_state(uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.contest_passport_state(uuid, uuid, boolean) to service_role;

-- --- Contest Engine Phase 3, Slice 3.4: chụp hạng BXH mỗi ngày (cột "Thay
-- đổi" ▲▼, K9). Xem migrations/archive/20260928_add_contest_rank_snapshots.sql. ---

create table if not exists public.contest_rank_snapshots (
  contest_id uuid not null references public.contests (id) on delete cascade,
  kind text not null check (kind in ('popular', 'trending')),
  snapshot_day date not null,       -- ngày theo giờ Việt Nam
  submission_id uuid not null,
  rank integer not null check (rank > 0),
  created_at timestamptz not null default now(),
  primary key (contest_id, kind, snapshot_day, submission_id),
  constraint contest_rank_snapshots_submission_fk foreign key (submission_id, contest_id)
    references public.contest_submissions (id, contest_id) on delete cascade
);

alter table public.contest_rank_snapshots enable row level security;
revoke all on public.contest_rank_snapshots from anon, authenticated;

-- Chụp hạng của 1 cuộc thi cho ngày p_day (mặc định: hôm nay giờ VN).
-- Trả số dòng đã ghi (0 nếu ngoài giai đoạn hoặc đã chụp).
create or replace function public.snapshot_contest_ranks(p_contest_id uuid, p_day date default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status public.contest_status;
  v_filtered boolean;
  v_day date := coalesce(p_day, (now() at time zone 'Asia/Ho_Chi_Minh')::date);
  v_total integer := 0;
  v_page integer;
  v_rank integer;
  v_at timestamptz;
  v_id uuid;
  r record;
begin
  select c.status, coalesce(c.scoring_config ->> 'popular_formula_id', 'popular-v2') = 'popular-v2'
    into v_status, v_filtered
    from public.contests c where c.id = p_contest_id;
  if v_status is null then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;

  -- Bảng phiếu bình chọn: chỉ biến động trong khung bình chọn. Cùng nguồn với
  -- BXH công khai: phiếu đã lọc (popular-v2) hoặc phiếu thô (popular-v1).
  if v_status in ('submission_open', 'submission_closed', 'community_voting') and exists (
    select 1 from public.contests c where c.id = p_contest_id
      and c.voting_start is not null and now() >= c.voting_start
  ) and not exists (
    select 1 from public.contest_rank_snapshots s
     where s.contest_id = p_contest_id and s.kind = 'popular' and s.snapshot_day = v_day
  ) then
    v_rank := null; v_at := null; v_id := null;
    loop
      v_page := 0;
      for r in
        select * from public.get_contest_score_ranking(p_contest_id, 'popular', 100, v_rank, v_at, v_id) where v_filtered
        union all
        select * from public.get_contest_ranking(p_contest_id, 100, v_rank, v_at, v_id) where not v_filtered
      loop
        insert into public.contest_rank_snapshots (contest_id, kind, snapshot_day, submission_id, rank)
        values (p_contest_id, 'popular', v_day, r.submission_id, r.rank);
        v_page := v_page + 1;
        v_rank := r.rank; v_at := r.submitted_at; v_id := r.submission_id;
      end loop;
      v_total := v_total + v_page;
      exit when v_page < 100;
    end loop;
  end if;

  -- Trending: từ lúc nhận bài đến hết chấm (cùng tập cuộc thi được cron tính lại điểm).
  if v_status in ('submission_open', 'submission_closed', 'community_voting', 'judging') and not exists (
    select 1 from public.contest_rank_snapshots s
     where s.contest_id = p_contest_id and s.kind = 'trending' and s.snapshot_day = v_day
  ) then
    v_rank := null; v_at := null; v_id := null;
    loop
      v_page := 0;
      for r in select * from public.get_contest_score_ranking(p_contest_id, 'trending', 100, v_rank, v_at, v_id) loop
        insert into public.contest_rank_snapshots (contest_id, kind, snapshot_day, submission_id, rank)
        values (p_contest_id, 'trending', v_day, r.submission_id, r.rank);
        v_page := v_page + 1;
        v_rank := r.rank; v_at := r.submitted_at; v_id := r.submission_id;
      end loop;
      v_total := v_total + v_page;
      exit when v_page < 100;
    end loop;
  end if;

  return v_total;
end;
$$;

revoke execute on function public.snapshot_contest_ranks(uuid, date) from public, anon, authenticated;
grant execute on function public.snapshot_contest_ranks(uuid, date) to service_role;

create index if not exists contest_awards_payout_txn_idx
  on public.contest_awards (payout_transaction_id) where payout_transaction_id is not null;

-- Admins obtain signed upload tokens through /api/admin/contests/image-upload.
-- No direct client write policies: the service role issues scoped tokens.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('contest-images', 'contest-images', true, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = excluded.public,
  file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "contest images are public" on storage.objects;
create policy "contest images are public" on storage.objects for select to anon, authenticated
  using (bucket_id = 'contest-images');

-- Open due contests atomically on access; cron remains a fallback.
create or replace function public.open_due_contest(p_contest_id uuid)
returns setof public.contests
language plpgsql security definer set search_path = public
as $$
declare
  v_contest public.contests;
begin
  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest not found' using hint = 'contest_not_found';
  end if;
  if v_contest.status = 'announced'
     and now() >= v_contest.submission_start and now() < v_contest.submission_end then
    v_contest := public.transition_contest_status(p_contest_id, 'submission_open', null, 'Automatic: scheduled opening on access');
    return next v_contest;
  end if;
  return;
end;
$$;
revoke execute on function public.open_due_contest(uuid) from public, anon, authenticated;
grant execute on function public.open_due_contest(uuid) to service_role;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/12_content_retention.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 12 — Lưu trữ / dọn nội dung  (12_content_retention.sql)
-- =======================================================================
-- Phạm vi: content_purged_at trên books/chapters + index hàng chờ dọn (cron
-- purge-deleted-content).
--
-- Đối tượng tạo trong file này:
--   Bảng: chapter_notes (đặt ở đây vì trigger dọn ghi chú cần cột
--     content_purged_at của file này)
--   Hàm: purge_chapter_notes
--   Thêm cột vào bảng của file trước:
--     chapters.content_purged_at, books.content_purged_at
--
-- Gộp từ migration (migrations/archive/):
--   20260908_add_content_purge_retention.sql
--   + migrations/20260929_add_hot_path_indexes.sql (phần của file này)
--   + migrations/20261009_chapter_notes.sql
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- --- Dọn NỘI DUNG NẶNG (không xoá hàng) của truyện/chương đã xoá quá 30
-- ngày — tối ưu dung lượng, giữ hàng metadata vĩnh viễn cho audit trail.
-- KHÔNG xoá thật (orders.book_id/author_name_agreements.book_id tham
-- chiếu books không có ON DELETE CASCADE). Xem
-- migrations/archive/20260908_add_content_purge_retention.sql +
-- api/admin/cron/purge-deleted-content/route.ts. ---
alter table public.chapters
  add column content_purged_at timestamptz;

alter table public.books
  add column content_purged_at timestamptz;

create index if not exists chapters_pending_purge_idx
  on public.chapters (removed_at) where removed_at is not null and content_purged_at is null;
create index if not exists books_pending_purge_idx
  on public.books (deleted_at) where deleted_at is not null and content_purged_at is null;

-- Chapter notes / outline: 20261009_chapter_notes.sql

create table if not exists public.chapter_notes (
  chapter_id uuid primary key references public.chapters (id) on delete cascade,
  notes text not null default '' check (char_length(notes) <= 10000),
  updated_at timestamptz not null default now()
);

alter table public.chapter_notes enable row level security;
drop policy if exists "authors manage notes on their own chapters" on public.chapter_notes;
create policy "authors manage notes on their own chapters" on public.chapter_notes for all
  using (exists (select 1 from public.chapters c join public.books b on b.id = c.book_id
    where c.id = chapter_id and b.author_id = auth.uid() and b.deleted_at is null))
  with check (exists (select 1 from public.chapters c join public.books b on b.id = c.book_id
    where c.id = chapter_id and b.author_id = auth.uid() and b.deleted_at is null));

revoke all on public.chapter_notes from anon;
revoke truncate, references, trigger on public.chapter_notes from public, authenticated;
grant select, insert, update, delete on public.chapter_notes to authenticated;
grant all on public.chapter_notes to service_role;

create or replace function public.purge_chapter_notes() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.content_purged_at is not null and old.content_purged_at is null then
    delete from public.chapter_notes where chapter_id = new.id;
  end if;
  return new;
end $$;
revoke all on function public.purge_chapter_notes() from public, anon, authenticated;
drop trigger if exists chapter_purge_notes on public.chapters;
create trigger chapter_purge_notes after update of content_purged_at on public.chapters
for each row execute function public.purge_chapter_notes();

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/13_content_reports.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

begin;
create table public.content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references auth.users(id),
  book_id uuid not null references public.books(id),
  chapter_id uuid references public.chapters(id),
  reason text not null check (reason in ('offensive', 'age_rating', 'plagiarism')),
  description text not null check (length(trim(description)) between 10 and 3000),
  evidence_url text check (length(evidence_url) <= 2000 and evidence_url ~ '^https?://'),
  book_title text not null,
  chapter_title text,
  book_slug text not null,
  status text not null default 'pending' check (status in ('pending', 'reviewing', 'resolved', 'dismissed')),
  resolution_note text check (length(resolution_note) <= 3000),
  reviewed_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (status not in ('resolved', 'dismissed') or (reviewed_by is not null and resolution_note is not null and length(trim(resolution_note)) > 0))
);
create unique index content_reports_open_book on public.content_reports(reporter_id, book_id)
  where chapter_id is null and status in ('pending', 'reviewing');
create unique index content_reports_open_chapter on public.content_reports(reporter_id, chapter_id)
  where chapter_id is not null and status in ('pending', 'reviewing');
create index content_reports_queue on public.content_reports(status, created_at desc);
alter table public.content_reports enable row level security;
-- Only server endpoints can read/write: they resolve the signed app session
-- and check the current admin role. Reporter identity is never public.
revoke all on public.content_reports from public, anon, authenticated;
grant select, insert, update on public.content_reports to service_role;

-- Content flag terms (warn before publishing): 20261009_content_flag_terms.sql
create table if not exists public.content_flag_terms (
  id uuid primary key default gen_random_uuid(),
  term text not null unique check (char_length(btrim(term)) between 1 and 100),
  -- Shown to the author next to the match, e.g. "Cân nhắc dán nhãn 18+".
  note text check (char_length(note) <= 300),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.content_flag_terms enable row level security;
revoke all on public.content_flag_terms from public, anon, authenticated;
grant all on public.content_flag_terms to service_role;
commit;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/14_age_ratings.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- 14_age_ratings.sql — Nhãn độ tuổi + cảnh báo nội dung cấp truyện
-- (books.age_rating / content_warnings / age_rating_locked_*), nhật ký
-- book_age_rating_events, admin_set_book_age_rating, xác thực tuổi qua CCCD
-- (cccd_birth_year, is_age_verified_adult, viewer_can_read_adult), và thay
-- policy SELECT công khai của chapters để chặn truyện 18+ với người chưa
-- xác thực tuổi, và view adult_audio_narration_ids (audio gắn chương 18+).
--
-- Gộp từ migration: migrations/20261002_book_age_ratings.sql (bỏ phần ghi
-- sự kiện cho truyện đã có — project mới chưa có truyện nào).
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql (profiles,
-- identity_verifications), 02_books_and_chapters.sql (books, chapters),
-- 08_audio.sql (chapter_audio_links).
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- ---------------------------------------------------------------------
-- 1. Cột + ràng buộc
-- ---------------------------------------------------------------------
ALTER TABLE public.books
  ADD COLUMN IF NOT EXISTS age_rating text NOT NULL DEFAULT 'all',
  ADD COLUMN IF NOT EXISTS content_warnings text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS age_rating_locked_at timestamptz,
  ADD COLUMN IF NOT EXISTS age_rating_locked_by uuid REFERENCES auth.users (id) ON DELETE SET NULL;

ALTER TABLE public.books DROP CONSTRAINT IF EXISTS books_age_rating_check;
ALTER TABLE public.books ADD CONSTRAINT books_age_rating_check
  CHECK (age_rating IN ('all', '16', '18'));

ALTER TABLE public.books DROP CONSTRAINT IF EXISTS books_content_warnings_check;
ALTER TABLE public.books ADD CONSTRAINT books_content_warnings_check
  CHECK (content_warnings <@ ARRAY[
    'violence', 'gore', 'gore_extreme', 'sexual_mild', 'sexual_explicit', 'self_harm',
    'abuse', 'domestic_violence', 'horror', 'substances', 'profanity'
  ]::text[]);

ALTER TABLE public.books DROP CONSTRAINT IF EXISTS books_age_rating_warnings_check;
ALTER TABLE public.books ADD CONSTRAINT books_age_rating_warnings_check
  CHECK (
    (cardinality(content_warnings) = 0 OR age_rating <> 'all')
    AND (NOT (content_warnings && ARRAY['gore_extreme', 'sexual_explicit', 'abuse']::text[]) OR age_rating = '18')
  );

ALTER TABLE public.books DROP CONSTRAINT IF EXISTS books_age_rating_lock_check;
ALTER TABLE public.books ADD CONSTRAINT books_age_rating_lock_check
  CHECK ((age_rating_locked_at IS NULL) = (age_rating_locked_by IS NULL));

-- Tác giả sửa nhãn qua PATCH /api/authoring/books/[bookId] (session thật,
-- RLS + GRANT cột như genre/tags). Cột khoá KHÔNG mở cho tác giả.
GRANT UPDATE (age_rating, content_warnings) ON public.books TO authenticated;

-- ---------------------------------------------------------------------
-- 2. Nhật ký
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.book_age_rating_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  book_id uuid NOT NULL REFERENCES public.books (id) ON DELETE CASCADE,
  -- null = sự kiện tạo truyện (trạng thái ban đầu).
  from_rating text,
  to_rating text NOT NULL,
  from_warnings text[],
  to_warnings text[] NOT NULL,
  locked boolean NOT NULL,
  actor_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
  actor_kind text NOT NULL CHECK (actor_kind IN ('author', 'admin', 'system')),
  reason text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS book_age_rating_events_book_idx
  ON public.book_age_rating_events (book_id, created_at);

ALTER TABLE public.book_age_rating_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "admins view book age rating events" ON public.book_age_rating_events;
CREATE POLICY "admins view book age rating events"
  ON public.book_age_rating_events FOR SELECT
  USING (EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.role IN ('admin', 'super_admin')
  ));

REVOKE INSERT, UPDATE, DELETE ON public.book_age_rating_events FROM anon, authenticated;

-- Actor admin hợp lệ của câu lệnh hiện tại (biến phiên do RPC admin đặt),
-- null nếu không có/không phải admin.
CREATE OR REPLACE FUNCTION public.age_rating_admin_actor()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_setting text := nullif(current_setting('vinh.age_rating_actor', true), '');
BEGIN
  IF v_setting IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.profiles WHERE id = v_setting::uuid AND role IN ('admin', 'super_admin')
  ) THEN
    RETURN v_setting::uuid;
  END IF;
  RETURN NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.age_rating_admin_actor() FROM public, anon, authenticated;

-- Chặn tác giả đổi nhãn khi admin đã khoá. Service-role/SQL tay không qua
-- RPC vẫn bị chặn — đổi nhãn đang khoá chỉ qua admin_set_book_age_rating.
CREATE OR REPLACE FUNCTION public.enforce_book_age_rating_lock()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF old.age_rating_locked_at IS NOT NULL
     AND (old.age_rating IS DISTINCT FROM new.age_rating
          OR old.content_warnings IS DISTINCT FROM new.content_warnings
          OR old.age_rating_locked_at IS DISTINCT FROM new.age_rating_locked_at)
     AND public.age_rating_admin_actor() IS NULL THEN
    RAISE EXCEPTION 'Age rating is locked by an admin'
      USING errcode = 'check_violation', hint = 'age_rating_locked';
  END IF;
  RETURN new;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.enforce_book_age_rating_lock() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS enforce_book_age_rating_lock ON public.books;
CREATE TRIGGER enforce_book_age_rating_lock
  BEFORE UPDATE OF age_rating, content_warnings, age_rating_locked_at ON public.books
  FOR EACH ROW EXECUTE FUNCTION public.enforce_book_age_rating_lock();

CREATE OR REPLACE FUNCTION public.log_book_age_rating_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin uuid := public.age_rating_admin_actor();
  v_actor uuid;
  v_kind text;
  v_reason text := nullif(current_setting('vinh.age_rating_reason', true), '');
BEGIN
  IF tg_op = 'UPDATE'
     AND old.age_rating IS NOT DISTINCT FROM new.age_rating
     AND old.content_warnings IS NOT DISTINCT FROM new.content_warnings
     AND (old.age_rating_locked_at IS NULL) = (new.age_rating_locked_at IS NULL) THEN
    RETURN new;
  END IF;

  IF v_admin IS NOT NULL THEN
    v_actor := v_admin;
    v_kind := 'admin';
  ELSIF auth.uid() IS NOT NULL AND auth.uid() = new.author_id THEN
    v_actor := auth.uid();
    v_kind := 'author';
    v_reason := NULL;
  ELSE
    v_actor := auth.uid();
    v_kind := 'system';
    v_reason := NULL;
  END IF;

  INSERT INTO public.book_age_rating_events
    (book_id, from_rating, to_rating, from_warnings, to_warnings, locked, actor_id, actor_kind, reason)
  VALUES (
    new.id,
    CASE WHEN tg_op = 'UPDATE' THEN old.age_rating END,
    new.age_rating,
    CASE WHEN tg_op = 'UPDATE' THEN old.content_warnings END,
    new.content_warnings,
    new.age_rating_locked_at IS NOT NULL,
    v_actor,
    v_kind,
    v_reason
  );
  RETURN new;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.log_book_age_rating_event() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS log_book_age_rating_event ON public.books;
CREATE TRIGGER log_book_age_rating_event
  AFTER INSERT OR UPDATE OF age_rating, content_warnings, age_rating_locked_at ON public.books
  FOR EACH ROW EXECUTE FUNCTION public.log_book_age_rating_event();

-- Admin/super_admin đặt nhãn, bắt buộc lý do. p_lock = true: khoá luôn (tác
-- giả không tự hạ được); false: mở khoá, trả quyền sửa cho tác giả.
CREATE OR REPLACE FUNCTION public.admin_set_book_age_rating(
  p_book_id uuid,
  p_admin_id uuid,
  p_rating text,
  p_warnings text[],
  p_reason text,
  p_lock boolean
) RETURNS public.books
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_book public.books;
BEGIN
  -- Kiểm lại ở DB vì service-role bỏ qua RLS.
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_admin_id AND role IN ('admin', 'super_admin')) THEN
    RAISE EXCEPTION 'Not an admin' USING errcode = 'insufficient_privilege';
  END IF;
  IF v_reason IS NULL THEN
    RAISE EXCEPTION 'Reason is required' USING errcode = 'check_violation', hint = 'age_rating_reason_required';
  END IF;

  PERFORM set_config('vinh.age_rating_actor', p_admin_id::text, true);
  PERFORM set_config('vinh.age_rating_reason', left(v_reason, 500), true);

  UPDATE public.books
     SET age_rating = p_rating,
         content_warnings = coalesce(p_warnings, '{}'),
         age_rating_locked_at = CASE WHEN p_lock THEN now() END,
         age_rating_locked_by = CASE WHEN p_lock THEN p_admin_id END
   WHERE id = p_book_id
   RETURNING * INTO v_book;

  -- Xoá biến phiên ngay — không để lọt sang câu lệnh khác cùng transaction.
  PERFORM set_config('vinh.age_rating_actor', '', true);
  PERFORM set_config('vinh.age_rating_reason', '', true);

  RETURN v_book; -- null nếu không có truyện
END;
$$;

REVOKE EXECUTE ON FUNCTION public.admin_set_book_age_rating(uuid, uuid, text, text[], text, boolean) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_book_age_rating(uuid, uuid, text, text[], text, boolean) TO service_role;

-- ---------------------------------------------------------------------
-- 3. Xác thực tuổi qua CCCD
-- ---------------------------------------------------------------------
-- Năm sinh từ số CCCD 12 số: chữ số 4 = thế kỷ + giới tính (0/1 → 1900,
-- 2/3 → 2000, 4/5 → 2100, 6/7 → 2200, 8/9 → 1800), chữ số 5-6 = 2 số cuối
-- năm sinh. null nếu không đúng định dạng.
CREATE OR REPLACE FUNCTION public.cccd_birth_year(p_cccd text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_cccd IS NULL OR p_cccd !~ '^[0-9]{12}$' THEN NULL
    ELSE (CASE substr(p_cccd, 4, 1)
            WHEN '0' THEN 1900 WHEN '1' THEN 1900
            WHEN '2' THEN 2000 WHEN '3' THEN 2000
            WHEN '4' THEN 2100 WHEN '5' THEN 2100
            WHEN '6' THEN 2200 WHEN '7' THEN 2200
            ELSE 1800
          END) + substr(p_cccd, 5, 2)::integer
  END;
$$;

-- Đủ 18 tuổi đã xác thực. Chỉ service_role gọi trực tiếp với user bất kỳ
-- (route server); khách/người dùng chỉ hỏi được cho CHÍNH MÌNH qua
-- viewer_can_read_adult() — không dò được tuổi người khác.
CREATE OR REPLACE FUNCTION public.is_age_verified_adult(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH today AS (SELECT (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS d)
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    JOIN public.identity_verifications iv ON iv.user_id = p.id AND iv.status = 'approved'
    CROSS JOIN today
    WHERE p.id = p_user_id
      AND p.cccd_verified
      AND public.cccd_birth_year(iv.cccd_number) IS NOT NULL
      AND (
        public.cccd_birth_year(iv.cccd_number) <= extract(year FROM today.d)::integer - 19
        OR (
          p.date_of_birth IS NOT NULL
          AND extract(year FROM p.date_of_birth)::integer = public.cccd_birth_year(iv.cccd_number)
          AND p.date_of_birth <= (today.d - interval '18 years')::date
        )
      )
  );
$$;

REVOKE EXECUTE ON FUNCTION public.is_age_verified_adult(uuid) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_age_verified_adult(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.viewer_can_read_adult()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT auth.uid() IS NOT NULL AND public.is_age_verified_adult(auth.uid());
$$;

REVOKE EXECUTE ON FUNCTION public.viewer_can_read_adult() FROM public;
GRANT EXECUTE ON FUNCTION public.viewer_can_read_adult() TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 4. RLS chapters: truyện 18+ chỉ cho người đã xác thực tuổi
-- ---------------------------------------------------------------------
-- (select ...) bọc hàm → Postgres tính 1 lần mỗi câu truy vấn (initplan),
-- không gọi lại cho từng hàng chương.
DROP POLICY IF EXISTS "published chapters follow their book's visibility" ON public.chapters;
CREATE POLICY "published chapters follow their book's visibility"
  ON public.chapters FOR SELECT
  USING (
    published AND EXISTS (
      SELECT 1 FROM public.books b
      WHERE b.id = book_id AND b.published AND b.deleted_at IS NULL
        AND (b.age_rating <> '18' OR (SELECT public.viewer_can_read_adult()))
    )
    OR EXISTS (SELECT 1 FROM public.books b WHERE b.id = book_id AND b.author_id = auth.uid())
  );

-- ---------------------------------------------------------------------
-- 5. Audio gắn với chương truyện 18+
-- ---------------------------------------------------------------------
-- Danh sách id audio đã gắn vào ít nhất 1 chương của truyện 18+ — app lọc
-- chúng khỏi các danh sách công khai (/audio, audio nổi bật, tìm kiếm, Kết
-- nối). View chạy quyền owner (bỏ qua RLS chapters) để khách cũng lọc được;
-- chỉ lộ id audio, không lộ nội dung chương. Người đã xác thực vẫn nghe
-- audio trong trang đọc chương (src/lib/audio/get-chapter-audio.ts).
CREATE OR REPLACE VIEW public.adult_audio_narration_ids AS
  SELECT DISTINCT l.audio_narration_id
  FROM public.chapter_audio_links l
  JOIN public.chapters c ON c.id = l.chapter_id
  JOIN public.books b ON b.id = c.book_id
  WHERE b.age_rating = '18';

GRANT SELECT ON public.adult_audio_narration_ids TO anon, authenticated, service_role;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/15_chapter_content_access.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- 15_chapter_content_access.sql — Chặn đọc chapters.content qua REST API
-- =======================================================================
-- anon/authenticated chỉ có SELECT từng cột của chapters, TRỪ `content`. Nội
-- dung chương chỉ đọc qua server (service-role) sau khi route kiểm quyền (đã
-- mua, độ tuổi, chủ sở hữu). INSERT/UPDATE content giữ nguyên.
--
-- Đặt CUỐI (sau mọi file thêm cột vào chapters: 02, 12…) vì danh sách cột tính
-- từ information_schema lúc chạy. Migration thêm cột chapters về sau phải tự
-- `grant select (<cột>) on public.chapters to anon, authenticated;`.
--
-- Gộp từ migration: migrations/20261002_chapter_content_access.sql
-- Phụ thuộc (phải chạy trước): 02_books_and_chapters.sql, 12_content_retention.sql.
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================
DO $$
DECLARE
  v_cols text;
BEGIN
  SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position)
    INTO v_cols
    FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'chapters' AND column_name <> 'content';

  EXECUTE 'REVOKE SELECT ON public.chapters FROM anon, authenticated';
  EXECUTE format('GRANT SELECT (%s) ON public.chapters TO anon, authenticated', v_cols);
END;
$$;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/16_contest_chapter_selection.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- Existing stories may enter with an explicit, immutable chapter selection.
-- Apply 20261009_chapter_publication_time.sql first on existing databases.
begin;


alter table public.chapters add column if not exists published_at timestamptz;

-- Historical publication times were not recorded; created_at is the fallback.
update public.chapters set published_at = created_at
where published and published_at is null;

create or replace function public.set_chapter_published_at()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.published_at := case when new.published then now() else null end;
  else
    new.published_at := old.published_at;
    if new.published and not old.published and old.published_at is null then
      new.published_at := now();
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists set_chapter_published_at on public.chapters;
create trigger set_chapter_published_at
before insert or update on public.chapters
for each row execute function public.set_chapter_published_at();




alter table public.contest_submissions add column if not exists selected_chapter_ids uuid[];
alter table public.contest_submissions drop constraint if exists contest_selection_nonempty;
alter table public.contest_submissions add constraint contest_selection_nonempty
  check (selected_chapter_ids is null or (cardinality(selected_chapter_ids) > 0 and array_position(selected_chapter_ids, null) is null));

-- Preserve server timestamps; publishing again must not reset the first publication.
create or replace function public.guard_contest_chapter_created_at()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then new.created_at := now();
  elsif new.created_at is distinct from old.created_at then
    raise exception 'Chapter creation time is immutable' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists guard_contest_chapter_created_at on public.chapters;
create trigger guard_contest_chapter_created_at before insert or update of created_at on public.chapters
for each row execute function public.guard_contest_chapter_created_at();

-- One predicate used by voting, scoring, statistics and event quests.
create or replace function public.contest_submission_has_chapter(p_submission_id uuid, p_chapter_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.contest_submissions s join public.chapters ch on ch.book_id = s.book_id
    where s.id = p_submission_id and ch.id = p_chapter_id
      and (s.selected_chapter_ids is null or ch.id = any(s.selected_chapter_ids))
  );
$$;
revoke all on function public.contest_submission_has_chapter(uuid, uuid) from public, anon, authenticated;
grant execute on function public.contest_submission_has_chapter(uuid, uuid) to service_role;


drop function if exists public.submit_contest_entry(uuid, uuid, uuid, text, jsonb);

create or replace function public.submit_contest_entry(
  p_contest_id uuid,
  p_book_id uuid,
  p_user_id uuid,
  p_rules_version text,
  p_eligibility_result jsonb,
  p_chapter_ids uuid[] default null
) returns public.contest_submissions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_book public.books;
  v_existing public.contest_submissions;
  v_result public.contest_submissions;
  v_max integer;
begin
  select * into v_contest from public.contests where id = p_contest_id for update;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.status <> 'submission_open'
     or now() < v_contest.submission_start or now() >= v_contest.submission_end then
    raise exception 'Contest is not accepting submissions' using hint = 'submission_closed';
  end if;
  if p_rules_version is distinct from v_contest.rules_version then
    raise exception 'Accepted rules version does not match' using hint = 'rules_version_mismatch';
  end if;

  select * into v_book from public.books where id = p_book_id for update;
  if not found then
    raise exception 'Book % not found', p_book_id using hint = 'book_not_found';
  end if;
  if v_book.author_id is distinct from p_user_id then
    raise exception 'Book is not owned by caller' using hint = 'not_owner';
  end if;
  if not v_book.published or v_book.deleted_at is not null then
    raise exception 'Book is not visible' using hint = 'book_not_visible';
  end if;

  perform 1 from public.chapters where book_id = p_book_id for update;
  if p_chapter_ids is not null then
    if cardinality(p_chapter_ids) = 0 or cardinality(p_chapter_ids) > 1000
       or cardinality(p_chapter_ids) <> (select count(distinct x) from unnest(p_chapter_ids) x)
       or (select count(*) from public.chapters ch
           where ch.book_id = p_book_id and ch.id = any(p_chapter_ids)
             and ch.published and ch.removed_at is null
             and ch.created_at >= v_contest.submission_start and ch.created_at < v_contest.submission_end
             and ch.published_at >= v_contest.submission_start and ch.published_at < v_contest.submission_end) <> cardinality(p_chapter_ids) then
      raise exception 'Invalid contest chapter selection' using hint = 'invalid_chapter_selection';
    end if;
    -- Recheck chapter limits under the same locks as the submission.
    if (select count(*) from public.chapters ch where ch.id = any(p_chapter_ids)) <
         coalesce((v_contest.eligibility_rules ->> 'min_published_chapters')::integer, 1)
       or (select sum(public.contest_word_count(ch.content)) from public.chapters ch where ch.id = any(p_chapter_ids)) <
         coalesce((v_contest.eligibility_rules ->> 'min_words')::integer, 0)
       or (select sum(public.contest_word_count(ch.content)) from public.chapters ch where ch.id = any(p_chapter_ids)) >
         coalesce((v_contest.eligibility_rules ->> 'max_words')::integer, 2147483647) then
      raise exception 'Chapter selection fails contest limits' using hint = 'not_eligible';
    end if;
  end if;
  if exists (
    select 1 from public.chapters
    where book_id = p_book_id and (p_chapter_ids is null or id = any(p_chapter_ids)) and removed_at is null and (price > 0 or audio_price > 0)
  ) then
    raise exception 'Every chapter must be free to enter a contest' using hint = 'paid_chapters';
  end if;

  if (v_contest.eligibility_rules ->> 'require_exclusive')::boolean and not v_book.is_exclusive then
    raise exception 'Contest requires an exclusive book' using hint = 'not_exclusive';
  end if;

  if exists (
    select 1 from public.contest_submissions s
    join public.contests oc on oc.id = s.contest_id
    where s.book_id = p_book_id
      and s.contest_id <> p_contest_id
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and oc.status not in ('results', 'archived')
      and (not (v_contest.eligibility_rules ->> 'allow_multi_contest')::boolean
           or not (oc.eligibility_rules ->> 'allow_multi_contest')::boolean)
  ) then
    raise exception 'Book is in another contest that does not allow multiple entries'
      using hint = 'multi_contest_conflict';
  end if;

  if jsonb_typeof(v_contest.eligibility_rules -> 'max_entries_per_author') = 'number' then
    v_max := (v_contest.eligibility_rules ->> 'max_entries_per_author')::integer;
    if (
      select count(*) from public.contest_submissions
      where contest_id = p_contest_id and author_id = p_user_id and book_id <> p_book_id
        and status in ('submitted', 'eligible', 'shortlisted')
    ) >= v_max then
      raise exception 'Author reached the entry limit for this contest' using hint = 'max_entries_reached';
    end if;
  end if;

  select * into v_existing from public.contest_submissions
  where contest_id = p_contest_id and book_id = p_book_id for update;

  if found then
    if v_existing.status = 'withdrawn'
       and (v_contest.eligibility_rules ->> 'allow_resubmit_after_withdraw')::boolean then
      update public.contest_submissions
         set selected_chapter_ids = p_chapter_ids, status = 'eligible',
             status_reason = null,
             status_changed_by = p_user_id,
             status_changed_at = now(),
             submitted_at = now(),
             rules_version_accepted = p_rules_version,
             rules_accepted_at = now(),
             eligibility_result = coalesce(p_eligibility_result, '[]'::jsonb)
       where id = v_existing.id
      returning * into v_result;

      insert into public.contest_submission_events (submission_id, from_status, to_status, actor_id, actor_kind, reason)
      values (v_result.id, 'withdrawn', 'eligible', p_user_id, 'author', 'resubmit');
      return v_result;
    end if;
    raise exception 'Book is already entered in this contest'
      using errcode = 'unique_violation', hint = 'already_submitted';
  end if;

  insert into public.contest_submissions (
    contest_id, book_id, author_id, status, status_changed_by,
    rules_version_accepted, rules_accepted_at, eligibility_result, selected_chapter_ids
  ) values (
    p_contest_id, p_book_id, p_user_id, 'eligible', p_user_id,
    p_rules_version, now(), coalesce(p_eligibility_result, '[]'::jsonb), p_chapter_ids
  )
  returning * into v_result;

  insert into public.contest_submission_events (submission_id, from_status, to_status, actor_id, actor_kind, reason)
  values (v_result.id, null, 'eligible', p_user_id, 'author', 'submit');
  return v_result;
end;
$$;

revoke all on function public.submit_contest_entry(uuid, uuid, uuid, text, jsonb, uuid[]) from public, anon, authenticated;
grant execute on function public.submit_contest_entry(uuid, uuid, uuid, text, jsonb, uuid[]) to service_role;

create or replace function public.contest_submissions_guard_write()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  select b.author_id into new.author_id from public.books b where b.id = new.book_id;
  if new.author_id is null then
    raise exception 'Book % not found', new.book_id using hint = 'book_not_found';
  end if;

  if tg_op = 'INSERT' then
    if new.status not in ('submitted', 'eligible') then
      raise exception 'A new submission must be submitted or eligible' using hint = 'invalid_status_transition';
    end if;
  else
    if new.selected_chapter_ids is distinct from old.selected_chapter_ids
       and not (old.status = 'withdrawn' and new.status = 'eligible') then
      raise exception 'Chapter selection is immutable' using hint = 'invalid_chapter_selection';
    end if;
    if new.contest_id is distinct from old.contest_id or new.book_id is distinct from old.book_id then
      raise exception 'Submission contest/book cannot change' using hint = 'submission_immutable';
    end if;
    if new.status is distinct from old.status
       and not public.contest_submission_transition_allowed(old.status, new.status) then
      raise exception 'Submission status cannot go from % to %', old.status, new.status
        using hint = 'invalid_status_transition';
    end if;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create or replace function public.chapters_block_paid_during_contest()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (new.price > 0 or new.audio_price > 0)
     and new.removed_at is null
     and exists (
       select 1 from public.contest_submissions s join public.contests c on c.id = s.contest_id
       where s.book_id = new.book_id and s.status in ('submitted', 'eligible', 'shortlisted')
         and c.status not in ('results', 'archived')
         and (s.selected_chapter_ids is null or new.id = any(s.selected_chapter_ids))
     ) then
    raise exception 'Chapter of a book in an active contest must be free'
      using errcode = 'check_violation', hint = 'contest_paid_chapter';
  end if;
  return new;
end;
$$;

create or replace function public.take_contest_snapshots_for_book(
  p_book_id uuid,
  p_old_chapter public.chapters default null,
  p_old_book public.books default null,
  p_submission_id uuid default null
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_book public.books;
  v_sub record;
  v_snap uuid;
  v_count integer := 0;
begin
  if (p_old_book).id is not null then
    v_book := p_old_book;
  else
    select * into v_book from public.books where id = p_book_id;
  end if;
  if v_book.id is null then
    return 0;
  end if;

  for v_sub in
    select s.id, s.contest_id
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    where s.book_id = p_book_id
      and (p_submission_id is null or s.id = p_submission_id)
      and s.status in ('submitted', 'eligible', 'shortlisted')
      and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging')
      and (c.status <> 'submission_open' or now() >= c.submission_end)
      and not exists (
        select 1 from public.contest_submission_snapshots x
        where x.submission_id = s.id and x.reason = 'submission_closed'
      )
  loop
    v_snap := null;
    insert into public.contest_submission_snapshots (submission_id, contest_id, reason, book_title, synopsis, genre, tags)
    values (v_sub.id, v_sub.contest_id, 'submission_closed', v_book.title, v_book.synopsis, v_book.genre, coalesce(v_book.tags, '{}'))
    on conflict (submission_id, reason) do nothing
    returning id into v_snap;
    continue when v_snap is null;

    insert into public.contest_submission_snapshot_chapters (snapshot_id, chapter_id, order_index, title, content, word_count, content_hash)
    select v_snap, ch.id, ch.order_index, ch.title, ch.content,
           public.contest_word_count(ch.content),
           encode(sha256(convert_to(ch.content, 'UTF8')), 'hex')
    from (
      select c.id, c.order_index, c.title, c.content
      from public.chapters c
      where c.book_id = p_book_id and public.contest_submission_has_chapter(v_sub.id, c.id) and c.published and c.removed_at is null
        and ((p_old_chapter).id is null or c.id <> (p_old_chapter).id)
      union all
      select (p_old_chapter).id, (p_old_chapter).order_index, (p_old_chapter).title, (p_old_chapter).content
      where (p_old_chapter).id is not null
        and (p_old_chapter).book_id = p_book_id
        and public.contest_submission_has_chapter(v_sub.id, (p_old_chapter).id)
        and (p_old_chapter).published
        and (p_old_chapter).removed_at is null
    ) ch;

    update public.contest_submission_snapshots s
       set chapter_count = t.n, total_words = t.words
      from (
        select count(*)::integer as n, coalesce(sum(word_count), 0)::integer as words
        from public.contest_submission_snapshot_chapters where snapshot_id = v_snap
      ) t
     where s.id = v_snap;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

create or replace function public.cast_contest_vote(
  p_user_id uuid,
  p_submission_id uuid
) returns public.contest_votes
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_contest public.contests;
  v_user_created timestamptz;
  v_vote public.contest_votes;
begin
  select * into v_sub from public.contest_submissions where id = p_submission_id;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  select * into v_contest from public.contests where id = v_sub.contest_id;

  if v_contest.status <> 'community_voting'
     or v_contest.voting_start is null or v_contest.voting_end is null
     or now() < v_contest.voting_start or now() >= v_contest.voting_end then
    raise exception 'Voting is not open' using hint = 'voting_closed';
  end if;

  if v_sub.status not in ('eligible', 'shortlisted') or not exists (
    select 1 from public.books b where b.id = v_sub.book_id and b.published and b.deleted_at is null
  ) then
    raise exception 'Entry cannot receive votes' using hint = 'entry_not_votable';
  end if;

  if v_sub.author_id = p_user_id then
    raise exception 'Authors cannot vote for their own entry' using hint = 'own_entry';
  end if;

  select created_at into v_user_created from auth.users where id = p_user_id;
  if v_user_created is null then
    raise exception 'User % not found', p_user_id using hint = 'user_not_found';
  end if;
  if v_user_created > now() - make_interval(days => (v_contest.vote_rules ->> 'min_account_age_days')::integer) then
    raise exception 'Account is too new to vote' using hint = 'account_too_new';
  end if;

  if (v_contest.vote_rules ->> 'require_completed_chapter')::boolean and not exists (
    select 1 from public.reading_history rh
    join public.chapters ch on ch.id = rh.chapter_id
    where rh.user_id = p_user_id
      and ch.book_id = v_sub.book_id and public.contest_submission_has_chapter(v_sub.id, ch.id)
      and ch.published and ch.removed_at is null
  ) then
    raise exception 'Read at least one chapter before voting' using hint = 'no_completed_chapter';
  end if;

  insert into public.contest_votes (contest_id, submission_id, user_id)
  values (v_sub.contest_id, p_submission_id, p_user_id)
  on conflict (submission_id, user_id) do nothing
  returning * into v_vote;

  if v_vote.id is null then
    raise exception 'Already voted for this entry' using hint = 'already_voted';
  end if;
  return v_vote;
end;
$$;

create or replace function public.get_contest_entries(
  p_contest_id uuid,              -- null = mọi cuộc thi công khai đang diễn ra (hub)
  p_sort text,                    -- 'new' | 'discover' | 'az'
  p_seed text,                    -- chỉ dùng cho 'discover'
  p_genre text,                   -- null = mọi thể loại
  p_limit integer,
  p_after_key text default null,  -- sort_key của dòng cuối trang trước
  p_after_id uuid default null,
  p_viewer_id uuid default null
) returns table (
  submission_id uuid,
  contest_id uuid,
  book_id uuid,
  author_id uuid,
  status public.contest_submission_status,
  submitted_at timestamptz,
  sort_key text,
  viewer_has_voted boolean,
  viewer_completed_chapter boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 100);
  v_after_ts timestamptz;
begin
  if p_sort not in ('new', 'discover', 'az') then
    raise exception 'Unknown sort %', p_sort using hint = 'invalid_sort';
  end if;
  if p_sort = 'discover' and coalesce(p_seed, '') = '' then
    raise exception 'Discover feed needs a seed' using hint = 'invalid_sort';
  end if;
  -- Ép kiểu cursor TRƯỚC truy vấn: OR trong SQL không đảm bảo đánh giá ngắn
  -- mạch, nên không được để p_after_key::timestamptz chạy trên cursor md5/tựa.
  if p_sort = 'new' and p_after_id is not null then
    begin
      v_after_ts := p_after_key::timestamptz;
    exception when others then
      raise exception 'Invalid cursor' using hint = 'invalid_cursor';
    end;
  end if;

  return query
  with entries as (
    select s.id, s.contest_id, s.book_id, s.author_id, s.status, s.submitted_at,
           case p_sort
             when 'new' then to_char(s.submitted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
             when 'discover' then md5(s.id::text || p_seed)
             else lower(b.title)
           end as sort_key
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    where s.status in ('eligible', 'shortlisted')
      and (
        (p_contest_id is not null and s.contest_id = p_contest_id and c.status <> 'draft')
        or (p_contest_id is null and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging'))
      )
      and (p_genre is null or b.genre = p_genre)
  ),
  page as (
    select e.* from entries e
    where p_after_id is null
       or (p_sort = 'new' and (e.submitted_at, e.id) < (v_after_ts, p_after_id))
       or (p_sort <> 'new' and (e.sort_key, e.id) > (p_after_key, p_after_id))
    order by
      case when p_sort = 'new' then e.submitted_at end desc,
      case when p_sort = 'new' then e.id end desc,
      case when p_sort <> 'new' then e.sort_key end asc,
      case when p_sort <> 'new' then e.id end asc
    limit v_limit
  )
  select p.id, p.contest_id, p.book_id, p.author_id, p.status, p.submitted_at, p.sort_key,
         p_viewer_id is not null and exists (
           select 1 from public.contest_votes v where v.submission_id = p.id and v.user_id = p_viewer_id
         ),
         p_viewer_id is not null and exists (
           select 1 from public.reading_history rh
           join public.chapters ch on ch.id = rh.chapter_id
           where rh.user_id = p_viewer_id and ch.book_id = p.book_id and public.contest_submission_has_chapter(p.id, ch.id) and ch.published and ch.removed_at is null
         )
  from page p
  order by
    case when p_sort = 'new' then p.submitted_at end desc,
    case when p_sort = 'new' then p.id end desc,
    case when p_sort <> 'new' then p.sort_key end asc,
    case when p_sort <> 'new' then p.id end asc;
end;
$$;

create or replace function public.refresh_contest_scores(
  p_contest_id uuid,
  p_force boolean default false,
  p_freeze boolean default false
) returns public.contest_score_state
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_state public.contest_score_state;
  -- Mặc định giống DEFAULT_SCORING_CONFIG (config.ts): cuộc thi tạo trước
  -- Slice 2.2 không có các khoá này trong scoring_config.
  v_ratio numeric;
  v_min_seconds integer;
  v_wpm integer;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if p_freeze and not (v_contest.status in ('results', 'archived') and v_contest.results_published_at is not null) then
    raise exception 'Scores can only be frozen after results are published' using hint = 'scores_not_final';
  end if;

  insert into public.contest_score_state (contest_id) values (p_contest_id) on conflict (contest_id) do nothing;
  select * into v_state from public.contest_score_state where contest_id = p_contest_id for update skip locked;
  if v_state.contest_id is null then
    -- Lần tính khác đang giữ khoá.
    select * into v_state from public.contest_score_state where contest_id = p_contest_id;
    return v_state;
  end if;
  if v_state.frozen_at is not null then
    return v_state;
  end if;
  if not p_force and v_state.refreshed_at is not null and v_state.refreshed_at > now() - interval '15 minutes' then
    return v_state;
  end if;

  v_ratio := coalesce((v_contest.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4);
  v_min_seconds := coalesce((v_contest.scoring_config ->> 'meaningful_read_min_seconds')::integer, 30);
  v_wpm := coalesce((v_contest.scoring_config ->> 'reading_words_per_minute')::integer, 250);

  with entries as (
    select s.id, s.book_id, s.author_id
    from public.contest_submissions s
    where s.contest_id = p_contest_id
  ),
  sessions as (
    select e.id as submission_id, rs.user_id, rs.chapter_id, rs.active_seconds, rs.start_time, rs.end_time, rs.id as session_id
    from entries e
    join public.reading_sessions rs on rs.book_id = e.book_id and public.contest_submission_has_chapter(e.id, rs.chapter_id)
    where rs.start_time >= v_contest.submission_start
      and rs.user_id <> e.author_id
      and rs.active_seconds > 0
  ),
  -- Chỉ đếm chữ cho chương thật sự có người đọc — không quét cả cuộc thi.
  chapter_need as (
    select ch.id as chapter_id,
           greatest(v_min_seconds, ceil(v_ratio * public.contest_word_count(ch.content) * 60.0 / v_wpm))::integer as need
    from public.chapters ch
    where ch.id in (select distinct chapter_id from sessions)
      and ch.published and ch.removed_at is null
  ),
  running as (
    select s.submission_id, s.user_id, s.end_time, n.need,
           sum(s.active_seconds) over (
             partition by s.submission_id, s.user_id, s.chapter_id
             order by s.start_time, s.session_id
             rows between unbounded preceding and current row
           ) as acc
    from sessions s
    join chapter_need n on n.chapter_id = s.chapter_id
  ),
  readers as (
    select r.submission_id, r.user_id, min(r.end_time) as reached_at
    from running r
    where r.acc >= r.need
      and not exists (
        select 1 from public.contest_fraud_signals f
        where f.contest_id = p_contest_id and f.status = 'confirmed' and f.user_id = r.user_id
          and (f.submission_id is null or f.submission_id = r.submission_id)
      )
    group by r.submission_id, r.user_id
  ),
  vote_counts as (
    select v.submission_id,
           count(*)::integer as raw,
           count(*) filter (where exists (
             select 1 from readers r where r.submission_id = v.submission_id and r.user_id = v.user_id
           ))::integer as filtered
    from public.contest_votes v
    where v.contest_id = p_contest_id
    group by v.submission_id
  ),
  reader_counts as (
    select r.submission_id,
           count(*)::integer as total,
           count(*) filter (where r.reached_at >= now() - interval '7 days')::integer as d7,
           count(*) filter (where r.reached_at >= now() - interval '14 days' and r.reached_at < now() - interval '7 days')::integer as prev
    from readers r
    group by r.submission_id
  )
  insert into public.contest_submission_scores
    (submission_id, contest_id, raw_votes, filtered_votes, valid_readers, readers_7d, readers_prev_7d, computed_at)
  select e.id, p_contest_id, coalesce(vc.raw, 0), coalesce(vc.filtered, 0),
         coalesce(rc.total, 0), coalesce(rc.d7, 0), coalesce(rc.prev, 0), now()
  from entries e
  left join vote_counts vc on vc.submission_id = e.id
  left join reader_counts rc on rc.submission_id = e.id
  on conflict (submission_id) do update
    set raw_votes = excluded.raw_votes,
        filtered_votes = excluded.filtered_votes,
        valid_readers = excluded.valid_readers,
        readers_7d = excluded.readers_7d,
        readers_prev_7d = excluded.readers_prev_7d,
        computed_at = excluded.computed_at;

  update public.contest_score_state
     set refreshed_at = now(),
         frozen_at = case when p_freeze then now() else null end,
         params = jsonb_build_object(
           'meaningful_read_ratio', v_ratio,
           'meaningful_read_min_seconds', v_min_seconds,
           'reading_words_per_minute', v_wpm)
   where contest_id = p_contest_id
  returning * into v_state;
  return v_state;
end;
$$;

create or replace function public.get_contest_entry_stats(p_submission_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_sub public.contest_submissions;
  v_start timestamptz;
  v_result jsonb;
begin
  select * into v_sub from public.contest_submissions where id = p_submission_id;
  if not found then
    raise exception 'Submission % not found', p_submission_id using hint = 'submission_not_found';
  end if;
  select submission_start into v_start from public.contests where id = v_sub.contest_id;

  with chapters as (
    select ch.id, ch.title, ch.order_index,
           row_number() over (order by ch.order_index, ch.id) as pos
    from public.chapters ch
    where ch.book_id = v_sub.book_id and public.contest_submission_has_chapter(v_sub.id, ch.id) and ch.published and ch.removed_at is null
  ),
  sessions as (
    select rs.user_id, rs.chapter_id, rs.active_seconds, rs.start_time, rs.source
    from public.reading_sessions rs
    where rs.book_id = v_sub.book_id and public.contest_submission_has_chapter(v_sub.id, rs.chapter_id)
      and rs.start_time >= v_start
      and rs.user_id <> v_sub.author_id
      and rs.active_seconds > 0
  ),
  readers as (
    select s.user_id,
           count(distinct (s.start_time at time zone 'Asia/Ho_Chi_Minh')::date) as days
    from sessions s
    group by s.user_id
  ),
  chapter_readers as (
    select distinct s.user_id, c.pos
    from sessions s
    join chapters c on c.id = s.chapter_id
  ),
  funnel as (
    select c.id, c.title, c.pos, count(cr.user_id)::integer as readers
    from chapters c
    left join chapter_readers cr on cr.pos = c.pos
    where c.pos <= 50
    group by c.id, c.title, c.pos
  ),
  continuation as (
    select a.pos,
           count(*)::numeric as prev_readers,
           count(b.user_id)::numeric as kept
    from chapter_readers a
    left join chapter_readers b on b.user_id = a.user_id and b.pos = a.pos + 1
    where a.pos < (select max(pos) from chapters)
    group by a.pos
  ),
  first_source as (
    select distinct on (s.user_id) s.user_id, coalesce(s.source, 'other') as source
    from sessions s
    order by s.user_id, s.start_time
  ),
  last_chapter as (
    select c.id from chapters c order by c.pos desc limit 1
  ),
  comments as (
    select ac.user_id
    from public.anchored_comments ac
    join chapters c on c.id = ac.chapter_id
    where ac.created_at >= v_start and ac.user_id <> v_sub.author_id
  ),
  follows as (
    select f.created_at
    from public.author_follows f
    where f.author_id = v_sub.author_id and f.created_at >= v_start
  )
  select jsonb_build_object(
    'since', v_start,
    'chapter_count', (select count(*) from chapters),
    'readers', (select count(*) from readers),
    'return_readers', (select count(*) from readers where days >= 2),
    'completed_readers', (
      select count(distinct rh.user_id) from public.reading_history rh
      where rh.chapter_id = (select id from last_chapter)
        and rh.read_at >= v_start and rh.user_id <> v_sub.author_id),
    'continue_rate', (
      select case when (select count(*) from chapters) < 2 or count(*) = 0 then null
                  else round(avg(kept / prev_readers), 4) end
      from continuation),
    'avg_session_seconds', (select round(avg(active_seconds))::integer from sessions),
    'sources', coalesce((
      select jsonb_agg(jsonb_build_object('source', x.source, 'readers', x.n) order by x.n desc, x.source)
      from (select source, count(*)::integer as n from first_source group by source) x), '[]'::jsonb),
    'funnel', coalesce((
      select jsonb_agg(jsonb_build_object('chapter_id', f.id, 'title', f.title, 'position', f.pos, 'readers', f.readers) order by f.pos)
      from funnel f), '[]'::jsonb),
    'comments', (select count(*) from comments),
    'commenters', (select count(distinct user_id) from comments),
    'new_followers', (select count(*) from follows),
    'new_followers_7d', (select count(*) from follows where created_at >= now() - interval '7 days'),
    'valid_readers', (select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = p_submission_id),
    'readers_7d', (select sc.readers_7d from public.contest_submission_scores sc where sc.submission_id = p_submission_id)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.get_contest_scoring_metrics(p_contest_id uuid)
returns table (
  submission_id uuid,
  submitted_at timestamptz,
  has_snapshot boolean,
  valid_readers integer,
  reader_depths double precision[],
  returning_readers integer,
  engaged_readers integer,
  valid_votes integer,
  judge_totals numeric[],
  active_judges integer
)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_contest public.contests;
  v_cfg jsonb;
  v_start timestamptz;
  v_end timestamptz;
  v_ratio numeric;
  v_min_seconds numeric;
  v_wpm numeric;
  v_max_wpm numeric;
  v_gap interval;
  v_min_active numeric;
  v_actions text[];
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;
  if v_contest.official_scoring_start is null then
    raise exception 'Official scoring window is not set' using hint = 'scoring_window_missing';
  end if;
  select config into v_cfg from public.contest_scoring_configs
  where contest_id = p_contest_id and version = v_contest.scoring_config_version;
  if v_cfg is null then
    raise exception 'Scoring config is missing' using hint = 'scoring_config_missing';
  end if;

  v_start := v_contest.official_scoring_start;
  v_end := v_contest.official_scoring_end;
  v_ratio := (v_cfg #>> '{valid_reader,meaningful_read_ratio}')::numeric;
  v_min_seconds := (v_cfg #>> '{valid_reader,meaningful_read_min_seconds}')::numeric;
  v_wpm := (v_cfg #>> '{valid_reader,reading_words_per_minute}')::numeric;
  v_max_wpm := (v_cfg #>> '{reading_depth,max_words_per_minute}')::numeric;
  v_gap := make_interval(mins => (v_cfg #>> '{return_visit,min_gap_minutes}')::integer);
  v_min_active := (v_cfg #>> '{return_visit,min_active_seconds}')::numeric;
  v_actions := array(select jsonb_array_elements_text(v_cfg -> 'engagement_actions'));

  return query
  with entries as (
    select s.id as sub_id, s.book_id, s.author_id, s.submitted_at as sub_at,
           snap.id as snap_id, snap.total_words
    from public.contest_submissions s
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    left join public.contest_submission_snapshots snap on snap.submission_id = s.id and snap.reason = 'submission_closed'
    where s.contest_id = p_contest_id and s.status in ('eligible', 'shortlisted')
  ),
  snap_ch as (
    select e.sub_id, sc.chapter_id, sc.word_count
    from entries e
    join public.contest_submission_snapshot_chapters sc on sc.snapshot_id = e.snap_id
    where sc.chapter_id is not null
  ),
  fraud as (
    select f.user_id as f_user, f.submission_id as f_sub
    from public.contest_fraud_signals f
    where f.contest_id = p_contest_id and f.status = 'confirmed' and f.user_id is not null
  ),
  sess as (
    select e.sub_id, rs.user_id as uid, rs.chapter_id as ch_id, rs.active_seconds as act,
           rs.start_time as st, rs.end_time as en, coalesce(rs.words_reached, 0) as reached, rs.id as sid
    from entries e
    join public.reading_sessions rs on rs.book_id = e.book_id
    where rs.start_time >= v_start and rs.start_time < v_end
      and rs.user_id <> e.author_id
      and rs.active_seconds > 0
      and not exists (select 1 from fraud f where f.f_user = rs.user_id and (f.f_sub is null or f.f_sub = e.sub_id))
  ),
  per_chapter as (
    select s.sub_id, s.uid, s.ch_id, sum(s.act) as act, max(s.reached) as reached, sc.word_count as words
    from sess s
    join snap_ch sc on sc.sub_id = s.sub_id and sc.chapter_id = s.ch_id
    group by s.sub_id, s.uid, s.ch_id, sc.word_count
  ),
  valid as (
    select distinct pc.sub_id, pc.uid
    from per_chapter pc
    where pc.act >= greatest(v_min_seconds, ceil(v_ratio * pc.words * 60.0 / v_wpm))
  ),
  depth as (
    select v.sub_id, v.uid,
           least(1.0, coalesce(
             sum(least(pc.reached::numeric, pc.act * v_max_wpm / 60.0, pc.words::numeric)) / nullif(max(e.total_words), 0),
             0)) as d
    from valid v
    join per_chapter pc on pc.sub_id = v.sub_id and pc.uid = v.uid
    join entries e on e.sub_id = v.sub_id
    group by v.sub_id, v.uid
  ),
  ordered as (
    select s.sub_id, s.uid, s.act, s.st, s.sid,
           case when lag(s.en) over w is null or s.st - lag(s.en) over w >= v_gap then 1 else 0 end as new_visit
    from sess s
    join valid v on v.sub_id = s.sub_id and v.uid = s.uid
    window w as (partition by s.sub_id, s.uid order by s.st, s.sid)
  ),
  visits as (
    select o.sub_id, o.uid, o.act,
           sum(o.new_visit) over (partition by o.sub_id, o.uid order by o.st, o.sid rows between unbounded preceding and current row) as visit_no
    from ordered o
  ),
  returners as (
    select x.sub_id, x.uid
    from (select vi.sub_id, vi.uid, vi.visit_no, sum(vi.act) as act from visits vi group by vi.sub_id, vi.uid, vi.visit_no) x
    where x.act >= v_min_active
    group by x.sub_id, x.uid
    having count(*) >= 2
  ),
  book_chapters as (
    select e.sub_id, ch.id as ch_id from entries e join public.chapters ch on ch.book_id = e.book_id and public.contest_submission_has_chapter(e.sub_id, ch.id)
  ),
  actions as (
    select bc.sub_id, ac.user_id as uid
    from public.anchored_comments ac join book_chapters bc on bc.ch_id = ac.chapter_id
    where 'comment' = any(v_actions) and ac.created_at >= v_start and ac.created_at < v_end
    union
    select bc.sub_id, cv.user_id
    from public.chapter_votes cv join book_chapters bc on bc.ch_id = cv.chapter_id
    where 'chapter_vote' = any(v_actions) and cv.created_at >= v_start and cv.created_at < v_end
    union
    select bc.sub_id, tv.user_id
    from public.character_trope_votes tv join book_chapters bc on bc.ch_id = tv.chapter_id
    where 'character_vote' = any(v_actions) and tv.created_at >= v_start and tv.created_at < v_end
    union
    select e.sub_id, rl.user_id
    from public.reading_list_items li
    join public.reading_lists rl on rl.id = li.list_id
    join entries e on e.book_id = li.book_id
    where 'reading_list' = any(v_actions) and li.added_at >= v_start and li.added_at < v_end
    union
    select e.sub_id, fo.follower_id
    from public.author_follows fo join entries e on e.author_id = fo.author_id
    where 'author_follow' = any(v_actions) and fo.created_at >= v_start and fo.created_at < v_end
  ),
  engaged as (
    select distinct a.sub_id, a.uid from actions a join valid v on v.sub_id = a.sub_id and v.uid = a.uid
  ),
  votes as (
    select cv.submission_id as sub_id, count(*)::integer as n
    from public.contest_votes cv
    join valid v on v.sub_id = cv.submission_id and v.uid = cv.user_id
    where cv.contest_id = p_contest_id and cv.created_at >= v_start and cv.created_at < v_end
    group by cv.submission_id
  ),
  judges as (
    select j.user_id as jid from public.contest_judges j where j.contest_id = p_contest_id and j.removed_at is null
  ),
  judge_cards as (
    select c.submission_id as sub_id, array_agg(c.total order by c.judge_id) as totals
    from public.contest_judge_scorecards c
    join judges j on j.jid = c.judge_id
    where c.contest_id = p_contest_id and c.status = 'finalized'
    group by c.submission_id
  )
  select e.sub_id,
         e.sub_at,
         e.snap_id is not null,
         (select count(*) from valid v where v.sub_id = e.sub_id)::integer,
         coalesce((select array_agg(d.d::double precision order by d.uid) from depth d where d.sub_id = e.sub_id), '{}'::double precision[]),
         (select count(*) from returners r where r.sub_id = e.sub_id)::integer,
         (select count(*) from engaged g where g.sub_id = e.sub_id)::integer,
         coalesce((select vo.n from votes vo where vo.sub_id = e.sub_id), 0),
         coalesce(jc.totals, '{}'::numeric[]),
         (select count(*) from judges)::integer
  from entries e
  left join judge_cards jc on jc.sub_id = e.sub_id
  order by e.sub_at, e.sub_id;
end;
$$;

create or replace function public.record_contest_activity(
  p_user_id uuid,
  p_event text,
  p_book_id uuid,
  p_chapter_id uuid default null
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_slot public.user_quest_pool;
  v_template public.task_templates;
  v_contest public.contests;
  v_entry record;
  v_sub uuid;
  v_author uuid;
  v_words integer;
  v_active integer;
  v_updated integer;
  v_meaningful boolean;
begin
  -- Thời gian đọc thật của chương (dùng chung cho Passport + nhiệm vụ).
  if p_event = 'chapter_completed' then
    select public.contest_word_count(ch.content) into v_words
    from public.chapters ch
    where ch.id = p_chapter_id and ch.book_id = p_book_id and ch.published and ch.removed_at is null;
    if v_words is null then
      return false;
    end if;
    select coalesce(sum(rs.active_seconds), 0)::integer into v_active
    from public.reading_sessions rs where rs.user_id = p_user_id and rs.chapter_id = p_chapter_id;
  end if;

  -- ===== Passport (Slice 3.2): mọi cuộc thi trong mùa có bài này =====
  for v_entry in
    select s.id as sub_id, s.author_id, c.*
    from public.contest_submissions s
    join public.contests c on c.id = s.contest_id
    join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
    where s.book_id = p_book_id and s.status in ('eligible', 'shortlisted')
      and c.status in ('submission_open', 'submission_closed', 'community_voting', 'judging')
      and s.author_id <> p_user_id
      and (p_event not in ('chapter_completed', 'comment') or public.contest_submission_has_chapter(s.id, p_chapter_id))
  loop
    if p_event = 'chapter_completed' then
      v_meaningful := v_active >= greatest(
        coalesce((v_entry.scoring_config ->> 'meaningful_read_min_seconds')::numeric, 30),
        ceil(coalesce((v_entry.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4) * v_words * 60.0
             / coalesce((v_entry.scoring_config ->> 'reading_words_per_minute')::numeric, 250)));
      if v_meaningful then
        insert into public.contest_passport_reads (user_id, contest_id, submission_id, chapter_id, read_day, hidden_gem)
        values (p_user_id, v_entry.id, v_entry.sub_id, p_chapter_id, (now() at time zone 'Asia/Ho_Chi_Minh')::date,
          coalesce((select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = v_entry.sub_id), 0)
            < coalesce((v_entry.scoring_config ->> 'hidden_gem_max_readers')::integer, 100)
          or p_book_id not in (
            select s2.book_id from public.contest_submissions s2
            join public.books b2 on b2.id = s2.book_id and b2.published and b2.deleted_at is null
            where s2.contest_id = v_entry.id and s2.status in ('eligible', 'shortlisted')
            order by b2.view_count desc, s2.submitted_at asc, s2.id asc
            limit 10))
        on conflict (user_id, contest_id, chapter_id, read_day) do nothing;
      end if;
    end if;
    perform public.contest_passport_state(p_user_id, v_entry.id, true);
  end loop;

  -- ===== Nhiệm vụ sự kiện (Slice 3.1) =====
  select * into v_slot from public.user_quest_pool
  where user_id = p_user_id and pool_date = current_date and slot_kind = 'event';
  if v_slot.id is null then
    return false;
  end if;
  select * into v_template from public.task_templates where id = v_slot.task_template_id;
  if not (
    (p_event = 'chapter_completed' and v_template.contest_action in ('read_entry_chapter', 'read_hidden_gem'))
    or (p_event = 'comment' and v_template.contest_action = 'comment_entry')
    or (p_event = 'reading_list_add' and v_template.contest_action = 'save_entry')
    or (p_event = 'vote' and v_template.contest_action = 'vote_entry')
  ) then
    return false;
  end if;

  select * into v_contest from public.contests where id = v_slot.contest_id;
  select s.id, s.author_id into v_sub, v_author
  from public.contest_submissions s
  join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
  where s.contest_id = v_slot.contest_id and s.book_id = p_book_id and s.status in ('eligible', 'shortlisted');
  if v_sub is null or v_author = p_user_id or (p_event in ('chapter_completed', 'comment') and not public.contest_submission_has_chapter(v_sub, p_chapter_id)) then
    return false;
  end if;

  if p_event = 'chapter_completed' then
    -- K7: tới cuối chương VÀ thời gian đọc thật ≥ ngưỡng đọc thật của cuộc thi.
    if v_active < greatest(
      coalesce((v_contest.scoring_config ->> 'meaningful_read_min_seconds')::numeric, 30),
      ceil(coalesce((v_contest.scoring_config ->> 'meaningful_read_ratio')::numeric, 0.4) * v_words * 60.0
           / coalesce((v_contest.scoring_config ->> 'reading_words_per_minute')::numeric, 250))) then
      return false;
    end if;
    if v_template.contest_action = 'read_hidden_gem' and not (
      coalesce((select sc.valid_readers from public.contest_submission_scores sc where sc.submission_id = v_sub), 0)
        < coalesce((v_contest.scoring_config ->> 'hidden_gem_max_readers')::integer, 100)
      or p_book_id not in (
        select s.book_id from public.contest_submissions s
        join public.books b on b.id = s.book_id and b.published and b.deleted_at is null
        where s.contest_id = v_slot.contest_id and s.status in ('eligible', 'shortlisted')
        order by b.view_count desc, s.submitted_at asc, s.id asc
        limit 10)
    ) then
      return false;
    end if;
  end if;

  insert into public.user_daily_tasks (user_id, template_id, task_date)
  values (p_user_id, v_template.id, v_slot.pool_date)
  on conflict (user_id, template_id, task_date) do nothing;
  update public.user_daily_tasks
     set progress = least(progress + 1, v_template.target_count),
         completed = (progress + 1) >= v_template.target_count
   where user_id = p_user_id and template_id = v_template.id and task_date = v_slot.pool_date and not completed;
  get diagnostics v_updated = row_count;
  return v_updated > 0;
end;
$$;

create or replace function public.contest_passport_state(p_user_id uuid, p_contest_id uuid, p_record_completion boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contest public.contests;
  v_read_entries integer;
  v_authors integer;
  v_finished integer;
  v_gems integer;
  v_comments integer;
  v_votes integer;
  v_days integer;
  v_milestones jsonb;
  v_done boolean;
  v_completed timestamptz;
begin
  select * into v_contest from public.contests where id = p_contest_id;
  if not found then
    raise exception 'Contest % not found', p_contest_id using hint = 'contest_not_found';
  end if;

  select count(distinct r.submission_id), count(distinct s.author_id), count(distinct r.read_day),
         count(distinct r.submission_id) filter (where r.hidden_gem)
    into v_read_entries, v_authors, v_days, v_gems
  from public.contest_passport_reads r
  join public.contest_submissions s on s.id = r.submission_id
  where r.user_id = p_user_id and r.contest_id = p_contest_id;

  select count(*) into v_finished
  from (
    select r.submission_id
    from public.contest_passport_reads r
    join public.contest_submissions s on s.id = r.submission_id
    join public.chapters ch on ch.id = r.chapter_id and ch.book_id = s.book_id and public.contest_submission_has_chapter(s.id, ch.id) and ch.published and ch.removed_at is null
    where r.user_id = p_user_id and r.contest_id = p_contest_id
    group by r.submission_id, s.book_id, s.id
    having count(distinct r.chapter_id) >= (
      select count(*) from public.chapters c2 where c2.book_id = s.book_id and public.contest_submission_has_chapter(s.id, c2.id) and c2.published and c2.removed_at is null)
  ) x;

  select count(*) into v_comments
  from public.anchored_comments ac
  join public.chapters ch on ch.id = ac.chapter_id
  join public.contest_submissions s on s.book_id = ch.book_id and s.contest_id = p_contest_id and s.status in ('eligible', 'shortlisted')
  where public.contest_submission_has_chapter(s.id, ac.chapter_id) and ac.user_id = p_user_id and ac.user_id <> s.author_id and ac.created_at >= v_contest.submission_start;

  select count(*) into v_votes
  from public.contest_votes v
  join public.contest_submissions s on s.id = v.submission_id and s.status in ('eligible', 'shortlisted')
  where v.user_id = p_user_id and v.contest_id = p_contest_id;

  v_milestones := jsonb_build_array(
    jsonb_build_object('code', 'read_entry', 'progress', least(v_read_entries, 1), 'target', 1),
    jsonb_build_object('code', 'read_3_authors', 'progress', least(v_authors, 3), 'target', 3),
    jsonb_build_object('code', 'finish_entry', 'progress', least(v_finished, 1), 'target', 1),
    jsonb_build_object('code', 'hidden_gem', 'progress', least(v_gems, 1), 'target', 1),
    jsonb_build_object('code', 'comment_entry', 'progress', least(v_comments, 1), 'target', 1),
    jsonb_build_object('code', 'vote_3', 'progress', least(v_votes, 3), 'target', 3),
    jsonb_build_object('code', 'return_3_days', 'progress', least(v_days, 3), 'target', 3)
  );
  v_done := not exists (
    select 1 from jsonb_array_elements(v_milestones) m where (m ->> 'progress')::integer < (m ->> 'target')::integer);

  if v_done and p_record_completion
     and v_contest.status in ('submission_open', 'submission_closed', 'community_voting', 'judging') then
    insert into public.contest_passports (user_id, contest_id) values (p_user_id, p_contest_id)
    on conflict (user_id, contest_id) do nothing;
  end if;
  select completed_at into v_completed from public.contest_passports where user_id = p_user_id and contest_id = p_contest_id;

  return jsonb_build_object('milestones', v_milestones, 'completed_at', v_completed);
end;
$$;

commit;

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/17_community_events.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- Community events: depends on 01_extensions_and_accounts.sql (profiles).
begin;
create table if not exists public.community_events (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 160),
  summary text not null check (char_length(btrim(summary)) between 1 and 500),
  overview text not null check (char_length(btrim(overview)) between 1 and 20000),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  venue text not null check (char_length(btrim(venue)) between 1 and 200),
  address text not null check (char_length(btrim(address)) between 1 and 500),
  city text not null check (char_length(btrim(city)) between 1 and 100),
  price_vnd bigint check (price_vnd between 0 and 100000000),
  ticket_url text check (ticket_url is null or (char_length(ticket_url) <= 2000 and ticket_url ~ '^https://')),
  banner_path text check (banner_path is null or banner_path ~ '^[a-f0-9-]+/event-[a-f0-9-]+\.(jpg|png|webp)$'),
  google_maps_url text check (
    google_maps_url is null or (
      char_length(google_maps_url) <= 2000 and
      google_maps_url ~* '^https://(maps\.app\.goo\.gl/[^/?#]+|goo\.gl/maps/[^/?#]+|(www\.)?google\.com(\.vn)?/maps([/?#]|$)|maps\.google\.com(\.vn)?([/?#]|$))'
    )
  ),
  category text not null default 'Cộng đồng' check (char_length(btrim(category)) between 1 and 100),
  organizer_bio text not null default '' check (char_length(organizer_bio) <= 500),
  travel_notes jsonb not null default '{}'::jsonb check (jsonb_typeof(travel_notes) = 'object'),
  games jsonb not null default '[]'::jsonb check (jsonb_typeof(games) = 'array' and jsonb_array_length(games) <= 20),
  status text not null default 'draft' check (status in ('draft', 'published')),
  hidden boolean not null default false,
  archived_at timestamptz,
  archived_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at)
);
create index if not exists community_events_public_schedule on public.community_events(starts_at, id)
  where status = 'published' and hidden = false;
create index if not exists community_events_organizer on public.community_events(organizer_id, created_at desc);
alter table public.community_events enable row level security;
-- Writes/private reads use narrow server endpoints with explicit owner/admin checks.
-- No direct browser writes: callers cannot impersonate organizers or unhide moderated events.
revoke all on public.community_events from public, anon, authenticated;
grant select on public.community_events to anon, authenticated;
grant all on public.community_events to service_role;
drop policy if exists "published community events are public" on public.community_events;
create policy "published community events are public" on public.community_events for select to anon, authenticated
  using (status = 'published' and hidden = false);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('event-banners', 'event-banners', true, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists "event banners are public" on storage.objects;
create policy "event banners are public" on storage.objects for select to anon, authenticated
  using (bucket_id = 'event-banners');
-- Signed upload tokens are issued server-side to authenticated users, within their own folder.
commit;
-- Notes: apply to staging, run docs/supabase/tests/20261015_community_events.test.sql,
-- and exercise create/edit/publish/moderation before production. No seed events or games.
-- Global Storage upload limit must be >= 10485760 bytes; existing 50 MiB audio setting suffices.

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/18_heavy_request_limits.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- Apply to each web/mobile Supabase project before HEAVY_REQUEST_LIMIT_STORE=supabase.
begin;
create table if not exists public.heavy_request_limits (
  subject uuid not null references auth.users(id) on delete cascade,
  scope text not null check (scope in ('audio-upload', 'manuscript-extract', 'identity-ocr')),
  hits integer not null check (hits >= 1),
  reset_at timestamptz not null,
  primary key (subject, scope)
);
alter table public.heavy_request_limits enable row level security;
revoke all on public.heavy_request_limits from public, anon, authenticated;

create or replace function public.consume_heavy_request_limit(
  p_subject uuid, p_scope text, p_limit integer, p_window_seconds integer
) returns table(allowed boolean, retry_after_seconds integer)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_now timestamptz := clock_timestamp();
  v_hits integer;
  v_reset timestamptz;
begin
  if p_subject is null or p_scope is null or p_scope not in ('audio-upload', 'manuscript-extract', 'identity-ocr')
    or p_limit is null or p_limit < 1 or p_limit > 100000
    or p_window_seconds is null or p_window_seconds < 1 or p_window_seconds > 86400 then
    raise exception 'Invalid rate limit parameters';
  end if;
  -- Unique-key row locking makes concurrent increments atomic across function instances.
  insert into public.heavy_request_limits as bucket(subject, scope, hits, reset_at)
    values (p_subject, p_scope, 1, v_now + make_interval(secs => p_window_seconds))
  on conflict (subject, scope) do update set
    hits = case when bucket.reset_at <= v_now then 1 else least(bucket.hits + 1, p_limit + 1) end,
    reset_at = case when bucket.reset_at <= v_now then v_now + make_interval(secs => p_window_seconds) else bucket.reset_at end
  returning hits, reset_at into v_hits, v_reset;
  return query select v_hits <= p_limit,
    case when v_hits <= p_limit then 0 else greatest(1, ceil(extract(epoch from (v_reset - v_now)))::integer) end;
end $$;
revoke all on function public.consume_heavy_request_limit(uuid, text, integer, integer) from public, anon, authenticated;
grant execute on function public.consume_heavy_request_limit(uuid, text, integer, integer) to service_role;
commit;
-- At most three rows per account; expired rows are reused, deleted accounts cascade.
-- No cron, extension, secrets or additional provider required.

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/19_manuscript_import_queue.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

begin;
create table if not exists public.manuscript_import_jobs (
  id uuid primary key,
  -- Retain cleanup metadata briefly even if auth user is deleted.
  owner_id uuid not null,
  status text not null default 'uploading' check (status in ('uploading','queued','processing','succeeded','failed')),
  input_path text not null,
  output_path text,
  attempts integer not null default 0 check (attempts between 0 and 3),
  lease_token uuid,
  lease_until timestamptz,
  available_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '1 hour',
  error_message text,
  created_at timestamptz not null default now()
);
create index if not exists manuscript_import_jobs_expiry on public.manuscript_import_jobs(expires_at);
create index if not exists manuscript_import_jobs_owner on public.manuscript_import_jobs(owner_id,status,expires_at);
alter table public.manuscript_import_jobs enable row level security;
revoke all on public.manuscript_import_jobs from public, anon, authenticated;
grant select, update, delete on public.manuscript_import_jobs to service_role;

insert into storage.buckets(id, name, public, file_size_limit)
values ('manuscript-imports', 'manuscript-imports', false, 4194304)
on conflict (id) do update set public=false, file_size_limit=4194304, allowed_mime_types=null;
-- No browser Storage policy: all paths are generated by authenticated server code.

create or replace function public.reserve_manuscript_import(p_id uuid, p_owner uuid)
returns table(created boolean, job_id uuid) language plpgsql security definer set search_path=public,pg_temp as $$
declare existing public.manuscript_import_jobs%rowtype;
begin
  if p_id is null or p_owner is null or not exists(select 1 from auth.users where id=p_owner) then
    raise exception 'Invalid import identity';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('manuscript-import-admission',0));
  select * into existing from public.manuscript_import_jobs where id=p_id;
  if found then
    if existing.owner_id <> p_owner or existing.expires_at <= clock_timestamp() then raise exception 'Import unavailable'; end if;
    return query select false, p_id; return;
  end if;
  if (select count(*) from public.manuscript_import_jobs where expires_at>clock_timestamp()
      and status in ('uploading','queued','processing') and owner_id=p_owner) >= 2 then
    raise exception using errcode='P0001', message='IMPORT_OWNER_FULL';
  end if;
  if (select count(*) from public.manuscript_import_jobs where expires_at>clock_timestamp()
      and status in ('uploading','queued','processing')) >= 20 then
    raise exception using errcode='P0001', message='IMPORT_QUEUE_FULL';
  end if;
  insert into public.manuscript_import_jobs(id,owner_id,input_path)
    values(p_id,p_owner,p_owner::text||'/'||p_id::text||'/input.docx');
  return query select true,p_id;
end $$;

create or replace function public.claim_manuscript_import()
returns setof public.manuscript_import_jobs language plpgsql security definer set search_path=public,pg_temp as $$
declare chosen uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('manuscript-import-worker',0));
  update public.manuscript_import_jobs set status='failed',error_message='Tải file bị gián đoạn. Vui lòng chọn lại file.'
    where status='uploading' and created_at<clock_timestamp()-interval '5 minutes';
  update public.manuscript_import_jobs set status='failed', error_message='Tác vụ đã hết số lần thử.', lease_token=null, lease_until=null
    where status='processing' and lease_until<=clock_timestamp() and attempts>=3;
  if exists(select 1 from public.manuscript_import_jobs where status='processing' and lease_until>clock_timestamp()) then return; end if;
  select id into chosen from public.manuscript_import_jobs
    where expires_at>clock_timestamp()+interval '3 minutes' and attempts<3 and available_at<=clock_timestamp()
      and (status='queued' or (status='processing' and lease_until<=clock_timestamp()))
    order by created_at for update skip locked limit 1;
  if chosen is null then return; end if;
  return query update public.manuscript_import_jobs set status='processing',attempts=attempts+1,
    lease_token=gen_random_uuid(),lease_until=clock_timestamp()+interval '180 seconds'
    where id=chosen returning *;
end $$;

create or replace function public.finish_manuscript_import(p_id uuid,p_token uuid,p_outcome text,p_output text default null)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare updated_count integer;
begin
  if p_outcome is null or p_outcome not in ('succeeded','failed','retry') then raise exception 'Invalid outcome'; end if;
  if p_outcome='succeeded' and not exists(select 1 from public.manuscript_import_jobs
    where id=p_id and p_output=owner_id::text||'/'||id::text||'/result-'||p_token::text||'.json') then
    raise exception 'Invalid output path';
  end if;
  update public.manuscript_import_jobs set
    status=case when p_outcome='retry' and attempts<3 then 'queued' when p_outcome='succeeded' then 'succeeded' else 'failed' end,
    output_path=case when p_outcome='succeeded' then p_output else null end,
    error_message=case when p_outcome='succeeded' then null else 'Không đọc được bản thảo. Vui lòng thử lại với file khác.' end,
    available_at=clock_timestamp()+make_interval(secs=>attempts*30),lease_token=null,lease_until=null
    where id=p_id and status='processing' and lease_token=p_token and lease_until>clock_timestamp() and expires_at>clock_timestamp();
  get diagnostics updated_count=row_count;
  return updated_count=1;
end $$;

revoke all on function public.reserve_manuscript_import(uuid,uuid) from public,anon,authenticated;
revoke all on function public.claim_manuscript_import() from public,anon,authenticated;
revoke all on function public.finish_manuscript_import(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.reserve_manuscript_import(uuid,uuid) to service_role;
grant execute on function public.claim_manuscript_import() to service_role;
grant execute on function public.finish_manuscript_import(uuid,uuid,text,text) to service_role;
commit;
-- Do not enable queue until migration AND cron worker are configured.

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/20_background_cron_activity.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- Sleep when empty; new work wakes the existing per-minute jobs transactionally.
begin;
create or replace function public.sync_background_cron_activity(p_worker text)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare wanted boolean; task_name text; task_command text; task_id bigint; task_active boolean;
begin
  if p_worker='publication' then
    task_name := 'vinh-publish-scheduled'; task_command := 'select public.invoke_publication_worker();';
  elsif p_worker='manuscript' then
    task_name := 'vinh-manuscript-imports'; task_command := 'select public.invoke_manuscript_import_worker();';
  else raise exception 'Unknown background worker'; end if;
  -- Serialize idle checks with wakes, without locking or updating cron.job directly.
  -- Only the official cron.alter_job API changes scheduler state.
  perform pg_advisory_xact_lock(hashtextextended('vinh-background-cron-activity',0));
  if to_regclass('cron.job') is not null then
    select jobid,active into task_id,task_active from cron.job where jobname=task_name
      and database=current_database() and command=task_command limit 1;
  end if;
  if p_worker='publication' then
    if to_regclass('public.chapter_publication_schedules') is null then return false; end if;
    select exists(select 1 from public.chapter_publication_schedules where status='pending') into wanted;
  else
    -- Finished results must remain eligible for eventual Storage expiry cleanup.
    select exists(select 1 from public.manuscript_import_jobs) into wanted;
  end if;
  if task_id is not null and task_active is distinct from wanted then
    perform cron.alter_job(job_id:=task_id,active:=wanted);
  end if;
  return wanted;
end $$;
revoke all on function public.sync_background_cron_activity(text) from public,anon,authenticated,service_role;

create or replace function public.wake_background_cron_trigger()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare task_name text; task_command text; task record;
begin
  if tg_table_schema<>'public' then raise exception 'Unexpected worker table'; end if;
  if tg_table_name='chapter_publication_schedules' then
    if new.status<>'pending' then return new; end if;
    if tg_op='UPDATE' and old.status='pending' then return new; end if;
    task_name := 'vinh-publish-scheduled'; task_command := 'select public.invoke_publication_worker();';
  elsif tg_table_name='manuscript_import_jobs' then
    task_name := 'vinh-manuscript-imports'; task_command := 'select public.invoke_manuscript_import_worker();';
  else raise exception 'Unexpected worker table'; end if;
  if to_regclass('cron.job') is null then return new; end if;
  -- Wait for an in-flight idle check before deciding whether to wake the job.
  -- This trigger never inspects or modifies other queue rows under the lock.
  perform pg_advisory_xact_lock(hashtextextended('vinh-background-cron-activity',0));
  for task in select jobid,active from cron.job where jobname=task_name
    and database=current_database() and command=task_command
  loop
    if not task.active then perform cron.alter_job(job_id:=task.jobid,active:=true); end if;
  end loop;
  return new;
end $$;
revoke all on function public.wake_background_cron_trigger() from public,anon,authenticated,service_role;

drop trigger if exists manuscript_cron_wake on public.manuscript_import_jobs;
create trigger manuscript_cron_wake after insert on public.manuscript_import_jobs
  for each row execute function public.wake_background_cron_trigger();
do $$ begin
  if to_regclass('public.chapter_publication_schedules') is not null then
    drop trigger if exists publication_cron_wake on public.chapter_publication_schedules;
    create trigger publication_cron_wake after insert or update of status on public.chapter_publication_schedules
      for each row execute function public.wake_background_cron_trigger();
  end if;
end $$;
-- Worker definitions and initial state synchronization are appended below.

create or replace function public.invoke_publication_worker()
returns bigint language plpgsql security definer set search_path = public, pg_temp as $$
declare v_url text; v_secret text; v_request bigint;
begin
  if to_regprocedure('public.sync_background_cron_activity(text)') is not null then
    if not public.sync_background_cron_activity('publication') then return null; end if;
  end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'publication_site_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'publication_cron_secret';
  if v_url is null or v_url !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?/?$' then
    raise exception 'Set publication_site_url to the Production HTTPS origin in Vault.';
  end if;
  if v_secret is null or length(v_secret) < 16 then
    raise exception 'Set publication_cron_secret in Vault to match Vercel CRON_SECRET.';
  end if;
  -- No HTTP request when there are no due schedules. The job still runs every minute.
  if not exists(select 1 from public.chapter_publication_schedules
    where status = 'pending' and starts_at + (next_index * interval_days) * interval '24 hours' <= now()) then
    return null;
  end if;
  select net.http_get(
    url := rtrim(v_url, '/') || '/api/authoring/cron/publish-scheduled',
    headers := jsonb_build_object('Authorization', 'Bearer ' || v_secret),
    timeout_milliseconds := 55000
  ) into v_request;
  return v_request;
end $$;

create or replace function public.invoke_manuscript_import_worker()
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare site text; secret text;
begin
  if to_regprocedure('public.sync_background_cron_activity(text)') is not null then
    if not public.sync_background_cron_activity('manuscript') then return null; end if;
  end if;
  if not exists(select 1 from public.manuscript_import_jobs
    where status in ('uploading','queued','processing') or expires_at<=now()) then return null; end if;
  select decrypted_secret into site from vault.decrypted_secrets where name='publication_site_url';
  select decrypted_secret into secret from vault.decrypted_secrets where name='publication_cron_secret';
  if site is null or site !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?/?$' or secret is null or length(secret)<16 then
    raise exception 'Configure publication_site_url and publication_cron_secret in Vault';
  end if;
  return net.http_get(url:=rtrim(site,'/')||'/api/authoring/cron/process-imports',
    headers:=jsonb_build_object('Authorization','Bearer '||secret), timeout_milliseconds:=60000);
end $$;

revoke all on function public.invoke_publication_worker() from public,anon,authenticated;
revoke all on function public.invoke_manuscript_import_worker() from public,anon,authenticated;
grant execute on function public.invoke_publication_worker() to service_role;
grant execute on function public.invoke_manuscript_import_worker() to service_role;
select public.sync_background_cron_activity('publication');
select public.sync_background_cron_activity('manuscript');
commit;
-- Notes: mirror in baseline/20_background_cron_activity.sql; regenerate docs/supabase/schema.sql.
-- Setup scripts call the same guard; worker functions retain their existing execute grants.

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>> migrations/baseline/99_seed_data.sql <<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- =======================================================================
-- Baseline 99 — Seed data  (99_seed_data.sql)
-- =======================================================================
-- Phạm vi: Dữ liệu danh mục cố định: task_templates, achievement_templates,
-- streak_milestones, service_tag_options.
--
-- Đối tượng tạo trong file này:
--   (chỉ INSERT — không tạo đối tượng mới)
--
-- Gộp từ migration (migrations/archive/):
--   20260917_add_design_audio_comments.sql,
--   20260917_seed_phase1_quests_achievements.sql,
--   20260918_add_streak_quests_and_time_windows.sql,
--   20260918_seed_recommendation_quest.sql,
--   20260919_add_bookmark_and_tag_achievements.sql,
--   20260919_add_characters.sql,
--   20260919_add_reading_behavior_achievements.sql
--   + scripts/seed_service_tag_options.sql (bỏ DELETE dọn seed cũ ở đầu script)
--
-- Phụ thuộc (phải chạy trước): 01_extensions_and_accounts.sql,
--   02_books_and_chapters.sql, 03_reading.sql, 04_wallet_and_payments.sql,
--   05_quests_and_achievements.sql, 06_social_and_messaging.sql,
--   09_orders_and_services.sql
-- Chỉ dùng cho project MỚI, TRỐNG — xem migrations/baseline/README.md.
-- =======================================================================

-- =======================================================================
-- SEED DATA — dữ liệu danh mục cố định (không phải dữ liệu người dùng),
-- gom từ các migration seed + scripts/seed_service_tag_options.sql để 1
-- project trống dựng xong là dùng được ngay. Giữ nguyên ON CONFLICT nên
-- chạy lại an toàn. KHÔNG chứa data fix 1 lần nào (UPDATE/DELETE backfill).
-- 5 task_templates gốc đã có ở 05_quests_and_achievements.sql (phần 7), seed
-- nhiệm vụ sự kiện cuộc thi ở 11_contests.sql (Slice 3.1).
-- =======================================================================

-- task_templates: từ migrations/archive/20260917_seed_phase1_quests_achievements.sql
INSERT INTO public.task_templates (code, title, description, for_role, quest_type, genre, target_count, reward_tokens, active)
VALUES
  ('reader_read_3_chapters', 'Đọc 3 chương bất kỳ', 'Đọc xong 3 chương của bất kỳ truyện nào hôm nay (ngoại trừ truyện tiên hiệp)', NULL, 'engagement', '!Tiên hiệp/ kiếm hiệp', 3, 10, true),
  ('reader_comment_1', 'Để lại 1 bình luận tốt', 'Bình luận điểm tốt ở bất kỳ chương nào bạn đang đọc.', NULL, 'engagement', NULL, 1, 8, true),
  ('reader_paragraph_comment', 'Soi từng câu chữ', 'Để lại 1 bình luận ngay tại dòng/đoạn văn bạn ấn tượng.', NULL, 'engagement', NULL, 1, 10, true),
  ('author_publish_chapter', 'Ra chương mới', 'Xuất bản 1 chương mới cho 1 trong các truyện của bạn.', 'author', 'discovery', NULL, 1, 20, true),
  ('narrator_upload_audio', 'Thu âm 1 chương', 'Đăng 1 audio lồng tiếng mới.', 'narrator', 'discovery', NULL, 1, 20, true),
  ('designer_upload_design', 'Đăng 1 thiết kế', 'Đăng 1 thiết kế/minh hoạ mới.', 'designer', 'discovery', NULL, 1, 20, true),
  ('reader_read_new_genre', 'Đọc thể loại mới', 'Đọc thử 1 chương thuộc thể loại bạn chưa từng đọc.', NULL, 'discovery', NULL, 1, 10, true),
  ('reader_follow_new_author', 'Theo dõi tác giả mới', 'Follow 1 tác giả bạn chưa từng theo dõi.', NULL, 'discovery', NULL, 1, 8, true),
  ('reader_add_wishlist', 'Thêm vào tủ sách', 'Thêm 1 truyện vào tủ sách/wishlist của bạn.', NULL, 'discovery', NULL, 1, 6, true),
  ('reader_complete_chapter', 'Hoàn thành 1 chương', 'Đọc hết 1 chương bất kỳ.', NULL, 'engagement', NULL, 1, 8, true),
  ('reader_complete_3_chapters', 'Kẻ nghiền chương', 'Đọc hết 3 chương bất kỳ.', NULL, 'engagement', NULL, 3, 12, true),
  ('author_interact_readers', 'Tác giả thân thiện', 'Trả lời ít nhất 2 bình luận của độc giả trong tác phẩm của mình.', 'author', 'engagement', NULL, 2, 15, true),
  ('reader_share_story', 'Chia sẻ truyện yêu thích', 'Chia sẻ 1 truyện bạn đang đọc ra ngoài (mạng xã hội, bạn bè).', NULL, 'engagement', NULL, 1, 10, true),
  ('reader_read_underrated', 'Ẩn danh nhưng hay', 'Đọc một truyện ít lượt xem (dưới 50 lượt xem).', NULL, 'discovery', NULL, 1, 10, true),
  ('reader_read_top_rated', 'Khám phá kho báu', 'Đọc 1 truyện được nhiều người xem (trên 300 lượt xem).', NULL, 'discovery', NULL, 1, 10, true)
ON CONFLICT (code) DO NOTHING;

-- achievement_templates: từ migrations/archive/20260917_seed_phase1_quests_achievements.sql
INSERT INTO public.achievement_templates (code, for_role, title, description, icon, color_token, metric, threshold, reward_tokens, active)
VALUES
  ('author_first_book', 'author', 'Tân binh cầm bút', 'Đăng và xuất bản truyện đầu tiên.', 'book', 'author', 'books_published', 1, 0, true),
  ('author_5_books', 'author', 'Cây bút sung sức', 'Xuất bản 5 truyện trên nền tảng.', 'trophy', 'author', 'books_published', 5, 50, true),
  ('author_10_books', 'author', 'Cây đại thụ', 'Xuất bản 10 truyện trên nền tảng.', 'trophy', 'author', 'books_published', 10, 100, true),
  ('narrator_first_audio', 'narrator', 'Giọng đọc đầu tiên', 'Đăng audio lồng tiếng đầu tiên.', 'mic', 'narrator', 'audio_published', 1, 0, true),
  ('narrator_5_audios', 'narrator', 'Giọng đọc sung sức', 'Đăng 5 audio lồng tiếng.', 'mic', 'narrator', 'audio_published', 5, 50, true),
  ('designer_first_design', 'designer', 'Nét vẽ đầu tay', 'Đăng thiết kế/minh hoạ đầu tiên.', 'brush', 'designer', 'design_published', 1, 0, true),
  ('designer_5_designs', 'designer', 'Cọ vẽ sung sức', 'Đăng 5 thiết kế/minh hoạ.', 'brush', 'designer', 'design_published', 5, 50, true),
  ('reader_genre_explorer', NULL, 'Đa di năng', 'Đọc tác phẩm thuộc 5 thể loại khác nhau.', 'trophy', 'reader', 'genres_read_count', 5, 50, true),
  ('reader_100_chapters', NULL, 'Đọc giả chuyên cần', 'Đọc từ 100 chương trở lên trên Vịnh.', 'book', 'reader', 'chapters_read', 100, 30, true),
  ('reader_500_chapters', NULL, 'Đại đọc giả', 'Đọc từ 500 chương trở lên trên Vịnh.', 'trophy', 'reader', 'chapters_read', 500, 80, true),
  ('reader_night_owl_master', NULL, 'Tri kỷ của đêm', 'Hoàn tất 30 lượt đọc vào khung giờ đêm (22h - 2h).', 'flame', 'reader', 'night_reads_count', 30, 80, true),
  ('reader_avid_reader', NULL, 'Mọt sách', 'Đọc từ 50 chương trở lên trên Vịnh.', 'book', 'reader', 'chapters_read', 50, 0, true)
ON CONFLICT (code) DO NOTHING;

-- task_templates: từ migrations/archive/20260917_add_design_audio_comments.sql
INSERT INTO public.task_templates (code, title, description, for_role, quest_type, genre, target_count, reward_tokens, active)
VALUES
  ('designer_interact_readers', 'Thiết kế thân thiện', 'Trả lời hoặc thả tim ít nhất 2 bình luận về thiết kế của bạn.', 'designer', 'engagement', NULL, 2, 15, true),
  ('narrator_interact_listeners', 'Giọng đọc thân thiện', 'Trả lời ít nhất 2 bình luận về audio của bạn.', 'narrator', 'engagement', NULL, 2, 15, true)
ON CONFLICT (code) DO NOTHING;

-- task_templates: từ migrations/archive/20260918_add_streak_quests_and_time_windows.sql
INSERT INTO public.task_templates (code, title, description, for_role, quest_type, genre, target_count, reward_tokens, active)
VALUES
  ('reader_night_owl_read', 'Cú đêm mê đọc', 'Đọc ít nhất 1 chương sách trong khoảng từ 22:00 - 02:00 sáng.', NULL, 'discovery', NULL, 1, 12, true),
  ('reader_morning_fly', 'Đón ngày mới cùng sách', 'Đọc 1 chương sách trong khoảng từ 06:00 - 09:00 sáng.', NULL, 'discovery', NULL, 1, 10, true),
  ('reader_tea_time', 'Độc giả giờ nghỉ', 'Đọc 1 chương sách trong khoảng từ 11:00 - 14:00.', NULL, 'discovery', NULL, 1, 10, true),
  ('reader_peak_hour_session', 'Giờ vàng của bạn', 'Mở ứng dụng/web và đọc trong khung giờ cố định (Sáng 7-9h hoặc Đêm 22-1h).', NULL, 'engagement', NULL, 1, 10, true),
  ('reader_3day_reading_streak', '3 ngày liên tiếp', 'Đọc ít nhất 1 chương mỗi ngày, 3 ngày liên tiếp.', NULL, 'engagement', NULL, 3, 20, true)
ON CONFLICT (code) DO NOTHING;

-- achievement_templates: từ migrations/archive/20260918_add_streak_quests_and_time_windows.sql
INSERT INTO public.achievement_templates (code, for_role, title, description, icon, color_token, metric, threshold, reward_tokens, active)
VALUES
  ('reader_streak_7d', NULL, 'Bền bỉ 7 ngày', 'Đọc sách liên tục 7 ngày không ngắt quãng.', 'flame', 'reader', NULL, NULL, 0, true),
  ('reader_streak_30d', NULL, 'Đam mê bất tận', 'Đọc sách liên tục 30 ngày không ngắt quãng.', 'flame', 'reader', NULL, NULL, 0, true),
  ('reader_streak_100d', NULL, 'Huyền thoại kiên trì', 'Đọc sách liên tục 100 ngày không ngắt quãng.', 'flame', 'reader', NULL, NULL, 0, true)
ON CONFLICT (code) DO NOTHING;

-- streak_milestones: từ migrations/archive/20260918_add_streak_quests_and_time_windows.sql
INSERT INTO public.streak_milestones (streak_days, reward_token, badge_id)
VALUES
  (7, 30, (SELECT id FROM public.achievement_templates WHERE code = 'reader_streak_7d')),
  (30, 150, (SELECT id FROM public.achievement_templates WHERE code = 'reader_streak_30d')),
  (100, 300, (SELECT id FROM public.achievement_templates WHERE code = 'reader_streak_100d'))
ON CONFLICT (streak_days) DO UPDATE SET badge_id = excluded.badge_id;

-- task_templates: từ migrations/archive/20260918_seed_recommendation_quest.sql
INSERT INTO public.task_templates (code, title, description, for_role, quest_type, genre, target_count, reward_tokens, active)
VALUES
  ('reader_view_recommendations', 'Xem gợi ý cho bạn', 'Xem trang giới thiệu của 3 tác phẩm trong mục gợi ý.', NULL, 'discovery', NULL, 3, 8, true)
ON CONFLICT (code) DO NOTHING;

-- achievement_templates: từ migrations/archive/20260919_add_reading_behavior_achievements.sql
INSERT INTO public.achievement_templates (code, for_role, title, description, icon, color_token, metric, threshold, reward_tokens, active)
VALUES
  ('reader_finish_story', NULL, 'Hoàn thành một hành trình', 'Đọc hết một truyện hoàn chỉnh.', 'book', 'reader', 'finished_stories_count', 1, 20, true),
  ('reader_read_series', NULL, 'Theo dõi một series', 'Đọc ít nhất 5 chương liên tiếp của cùng một truyện.', 'book', 'reader', 'longest_consecutive_chapters', 5, 15, true),
  ('reader_return_next_day', NULL, 'Quay lại ngày mai', 'Trở lại đọc tiếp sau ngày đầu tiên.', 'trophy', 'reader', 'distinct_reading_days_count', 2, 10, true),
  ('reader_read_multiple_sessions', NULL, 'Đọc nhiều phiên', 'Có ít nhất 3 phiên đọc trong ngày.', 'trophy', 'reader', 'max_reading_sessions_per_day', 3, 10, true),
  ('reader_continue_after_pause', NULL, 'Tiếp tục hành trình', 'Quay lại truyện sau 7 ngày không đọc.', 'trophy', 'reader', 'max_gap_days_same_book', 7, 15, true),
  ('reader_comeback_15d', NULL, 'Không bỏ cuộc', 'Quay lại truyện đã ngưng đọc được 15 ngày.', 'flame', 'reader', 'max_gap_days_same_book', 15, 20, true),
  ('reader_weekend_reader', NULL, 'Cuối tuần cùng truyện', 'Đọc sách trong cả 2 ngày thứ Bảy & Chủ Nhật.', 'flame', 'reader', 'weekend_both_days_read', 1, 15, true),
  ('reader_genre_loyalist', NULL, 'Kẻ săn thể loại', 'Đọc ≥5 truyện cùng thể loại.', 'trophy', 'reader', 'max_books_read_same_genre', 5, 30, true),
  ('reader_genre_switcher', NULL, 'Kẻ đổi vị', 'Đọc 5 thể loại khác nhau trong vòng 15 ngày.', 'trophy', 'reader', 'max_genres_within_15_days', 5, 40, true),
  ('reader_first_topup', NULL, 'Người ủng hộ đầu tiên', 'Thực hiện nạp token lần đầu tiên.', 'trophy', 'reader', 'topup_count', 1, 0, true)
ON CONFLICT (code) DO NOTHING;

-- achievement_templates: từ migrations/archive/20260919_add_bookmark_and_tag_achievements.sql
INSERT INTO public.achievement_templates (code, for_role, title, description, icon, color_token, metric, threshold, reward_tokens, active)
VALUES
  ('reader_tragedy_hunter', NULL, 'Người săn bi kịch', 'Hoàn thành 10 truyện có kết buồn.', 'trophy', 'reader', 'sad_ending_finished_count', 10, 50, true),
  ('reader_underdog_reader', NULL, 'Đi ngược số đông', 'Đọc hết 1 bộ truyện dưới 50 view.', 'trophy', 'reader', 'underrated_finished_count', 1, 20, true),
  ('reader_first_bookmark_collection', NULL, 'Bộ sưu tập đầu tiên', 'Bookmark 5 truyện.', 'trophy', 'reader', 'bookmarked_books_count', 5, 15, true),
  ('reader_genre_bookmark_collector', NULL, 'Nhà sưu tầm thể loại', 'Bookmark 5 truyện cùng genre.', 'trophy', 'reader', 'max_bookmarked_books_same_genre', 5, 20, true),
  ('reader_save_10_quotes', NULL, 'Người giữ ký ức', 'Lưu 10 đoạn yêu thích.', 'book', 'reader', 'saved_highlights_count', 10, 20, true)
ON CONFLICT (code) DO NOTHING;

-- achievement_templates: từ migrations/archive/20260919_add_characters.sql
INSERT INTO public.achievement_templates (code, for_role, title, description, icon, color_token, metric, threshold, reward_tokens, active)
VALUES
  ('reader_follow_villain', NULL, 'Kẻ tìm kiếm phản diện', 'Theo dõi 1 nhân vật villain.', 'trophy', 'reader', 'villain_followed_count', 1, 10, true),
  ('reader_follow_hero', NULL, 'Người yêu chính nghĩa', 'Theo dõi 1 nhân vật người hùng.', 'trophy', 'reader', 'hero_followed_count', 1, 10, true),
  ('reader_character_guardian', NULL, 'Người bảo hộ nhân vật', 'Follow một nhân vật và đọc toàn bộ chương có nhân vật đó.', 'trophy', 'reader', 'character_guardian_achieved', 1, 30, true)
ON CONFLICT (code) DO NOTHING;

-- task_templates: từ migrations/archive/20260919_add_characters.sql
INSERT INTO public.task_templates (code, title, description, for_role, quest_type, genre, target_count, reward_tokens, active)
VALUES
  ('reader_vote_trope', 'Bắt đúng gu nhân vật', 'Bình chọn mẫu hình nhân vật bạn thích nhất trong chương (vd: Ma vương, Trượng nghĩa, Lạnh lùng).', NULL, 'lore_hunt', NULL, 1, 10, true)
ON CONFLICT (code) DO NOTHING;

-- service_tag_options: từ scripts/seed_service_tag_options.sql (bỏ
-- "delete from public.service_tag_options" ở đầu script đó — chỉ để dọn
-- seed cũ trên DB đã có dữ liệu, không cần cho project trống).
insert into public.service_tag_options
  (service_type, group_key, group_label, label, sort_order, tier, rule, multi, optional, warn_text)
values
  -- illustration: Tầng 1 — Loại sản phẩm (chọn nhiều)
  ('illustration', 'g1', 'Loại sản phẩm', 'Bìa truyện/sách', 1, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Nhân vật đơn (character art)', 2, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Nhân vật nhóm/cảnh nhiều người', 3, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Vũ khí/trang bị', 4, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Bối cảnh/phong cảnh', 5, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Linh vật/thú cưng giả tưởng', 6, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Trang phục/thiết kế thời trang', 7, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Chibi/deform', 8, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Biểu tượng cảm xúc (emote pack)', 9, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Logo/huy hiệu/icon', 10, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Fanart', 11, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  ('illustration', 'g1', 'Loại sản phẩm', 'Tranh đôi/couple art', 12, 'Tầng 1', 'Chọn nhiều — quyết định gói của bạn xuất hiện ở nhóm tìm kiếm nào.', true, false, null),
  -- illustration: Tầng 2 — Phong cách nghệ thuật (chọn nhiều)
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Anime/manga', 1, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Bán tả thực', 2, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Tả thực', 3, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Chibi', 4, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Phẳng/vector (flat design)', 5, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Cổ trang/historical', 6, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Dark fantasy/gothic', 7, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Pixel art', 8, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', 'Tranh vẽ tay (painterly/màu nước)', 9, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  ('illustration', 'g2', 'Phong cách nghệ thuật', '3D/render', 10, 'Tầng 2', 'Chọn nhiều — chỉ khai đúng năng lực thật, khách đối chiếu với mẫu ở mục 11.', true, false, null),
  -- illustration: Tầng 3 — Mức độ hoàn thiện (chọn ĐÚNG 1 — mỗi mức là 1 gói giá riêng)
  ('illustration', 'g3', 'Mức độ hoàn thiện', 'Line art (chỉ nét)', 1, 'Tầng 3', 'Chọn 1 — mỗi mức giá là một gói riêng, không phải thẻ tự do.', false, false, null),
  ('illustration', 'g3', 'Mức độ hoàn thiện', 'Flat color (tô màu phẳng)', 2, 'Tầng 3', 'Chọn 1 — mỗi mức giá là một gói riêng, không phải thẻ tự do.', false, false, null),
  ('illustration', 'g3', 'Mức độ hoàn thiện', 'Full color + đổ bóng', 3, 'Tầng 3', 'Chọn 1 — mỗi mức giá là một gói riêng, không phải thẻ tự do.', false, false, null),
  ('illustration', 'g3', 'Mức độ hoàn thiện', 'Rendered chi tiết (painterly hoàn thiện cao)', 4, 'Tầng 3', 'Chọn 1 — mỗi mức giá là một gói riêng, không phải thẻ tự do.', false, false, null),
  -- illustration: Tầng 4 — Nội dung nhận (chọn nhiều, BẮT BUỘC, có cảnh báo)
  ('illustration', 'g4', 'Nội dung nhận', 'SFW (an toàn)', 1, 'Tầng 4', 'Bắt buộc khai báo — đây là căn cứ kiểm duyệt, không phải thẻ trang trí.', true, false, null),
  ('illustration', 'g4', 'Nội dung nhận', 'NSFW nhẹ (gợi cảm, không khỏa thân)', 2, 'Tầng 4', 'Bắt buộc khai báo — đây là căn cứ kiểm duyệt, không phải thẻ trang trí.', true, false, null),
  ('illustration', 'g4', 'Nội dung nhận', 'NSFW 18+ (cần xác thực tuổi cả hai bên)', 3, 'Tầng 4', 'Bắt buộc khai báo — đây là căn cứ kiểm duyệt, không phải thẻ trang trí.', true, false, 'Gói 18+ chỉ hiện với tài khoản đã xác thực tuổi. Cả bạn và khách đều phải xác thực trước khi mở đơn.'),
  ('illustration', 'g4', 'Nội dung nhận', 'Gore/máu me', 4, 'Tầng 4', 'Bắt buộc khai báo — đây là căn cứ kiểm duyệt, không phải thẻ trang trí.', true, false, 'Bản giao sẽ bị làm mờ mặc định trong hội thoại và không xuất hiện ở trang chủ.'),
  ('illustration', 'g4', 'Nội dung nhận', 'Fanart có bản quyền bên thứ ba', 5, 'Tầng 4', 'Bắt buộc khai báo — đây là căn cứ kiểm duyệt, không phải thẻ trang trí.', true, false, 'Rủi ro pháp lý về sở hữu trí tuệ thuộc về bạn. Vịnh gắn cảnh báo IP lên gói và không hỗ trợ khi chủ sở hữu khiếu nại.'),
  -- voice: Tầng 1 — Lồng tiếng (chọn nhiều, KHÔNG bắt buộc riêng — xem ANY_OF ở service-listing-service.ts)
  ('voice', 'v1', 'Lồng tiếng', 'Người kể chuyện', 1, 'Tầng 1', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận nhạc cụ.', true, true, null),
  ('voice', 'v1', 'Lồng tiếng', 'Thoại nhân vật một giọng', 2, 'Tầng 1', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận nhạc cụ.', true, true, null),
  ('voice', 'v1', 'Lồng tiếng', 'Thoại nhân vật nhiều giọng', 3, 'Tầng 1', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận nhạc cụ.', true, true, null),
  -- voice: Tầng 2 — Nhạc cụ (chọn nhiều, KHÔNG bắt buộc riêng)
  ('voice', 'v2', 'Nhạc cụ', 'Sáo', 1, 'Tầng 2', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận lồng tiếng. Cần ít nhất một thẻ ở một trong hai tầng.', true, true, null),
  ('voice', 'v2', 'Nhạc cụ', 'Piano', 2, 'Tầng 2', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận lồng tiếng. Cần ít nhất một thẻ ở một trong hai tầng.', true, true, null),
  ('voice', 'v2', 'Nhạc cụ', 'Trống', 3, 'Tầng 2', 'Chọn nhiều — bỏ trống nếu bạn chỉ nhận lồng tiếng. Cần ít nhất một thẻ ở một trong hai tầng.', true, true, null)
on conflict (service_type, group_key, label) do update
  set sort_order = excluded.sort_order, tier = excluded.tier, rule = excluded.rule,
      multi = excluded.multi, optional = excluded.optional, warn_text = excluded.warn_text;
