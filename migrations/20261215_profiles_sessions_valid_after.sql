-- =====================================================================
-- 20261215_profiles_sessions_valid_after.sql
--
-- Mốc thu hồi cookie phiên tự ký `vinh_session` (src/lib/session.ts).
--
-- Vấn đề: cookie chỉ được kiểm chữ ký + hạn (tới 30 ngày). Đặt lại mật
-- khẩu không làm cookie cũ mất hiệu lực, nên người đã lấy được cookie vẫn
-- mua chương / rút token được dù chủ tài khoản đã đổi mật khẩu
-- (docs/security-review-2026-09-21.md, F03).
--
-- Cách sửa: cookie mang thời điểm ký (issuedAt). /api/auth/reset-password
-- đặt `sessions_valid_after = now`; mọi cookie ký trước mốc đó bị từ chối ở
-- resolveViewer (src/lib/wallet/session.ts), requireAdmin và
-- /api/auth/session. NULL = chưa từng thu hồi, mọi cookie hợp lệ như cũ.
--
-- Quyền: authenticated/anon đã bị `revoke update on public.profiles`
-- (baseline 01), nên user không tự xoá mốc này qua REST được; chỉ
-- service-role ghi. Không cần GRANT gì thêm.
--
-- Idempotent: chạy lại không lỗi.
-- =====================================================================

alter table public.profiles
  add column if not exists sessions_valid_after timestamptz;

comment on column public.profiles.sessions_valid_after is
  'Cookie vinh_session ký trước mốc này bị từ chối (đặt khi đặt lại mật khẩu). NULL = chưa thu hồi.';

-- Notes — đã cập nhật cùng thay đổi này:
--   * migrations/baseline/01_extensions_and_accounts.sql (cột trong CREATE TABLE profiles)
--     → npm run build-schema sinh lại docs/supabase/schema.sql
--   * src/lib/supabase/types.ts (profiles Row + Insert)
--   * src/lib/session.ts (issuedAt, isSessionRevoked, requireAdmin)
--   * src/lib/wallet/session.ts (resolveViewer)
--   * src/app/api/auth/session/route.ts, src/app/api/auth/reset-password/route.ts
--
-- Thứ tự triển khai: chạy migration TRƯỚC khi deploy code — code mới
-- select cột này, thiếu cột thì truy vấn profiles lỗi và mọi người bị coi
-- như chưa đăng nhập.
