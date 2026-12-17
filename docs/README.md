# Mục lục tài liệu Vịnh

Tài liệu giữ nguyên đường dẫn vì code và migration đang trỏ tới chúng. Thêm tài liệu mới thì ghi vào đúng nhóm dưới đây. Tài liệu hướng dẫn một tính năng đã xong thì xoá, git history vẫn giữ bản cũ.

## 1. Quy tắc code và quy trình (đọc trước khi sửa code)

| File | Dùng khi |
|---|---|
| [CLAUDE.md](../CLAUDE.md), [AGENTS.md](../AGENTS.md) | Kiến trúc, quy ước auth/role, UI, data layer; Next.js 16 khác bản cũ |
| [DEV_WORKFLOW.md](DEV_WORKFLOW.md) | Quy trình dev → staging → production, viết và test migration |
| [migrations/baseline/README.md](../migrations/baseline/README.md) | Quy tắc schema baseline, `npm run build-schema` |
| [MIGRATION_GUIDE.md](MIGRATION_GUIDE.md) | Mẫu form dùng bộ component `src/components/ui/` |

## 2. Thiết lập và vận hành

| File | Dùng khi |
|---|---|
| [SUPABASE_SETUP.md](SUPABASE_SETUP.md) | Hai lớp session (§4), luồng OTP quên mật khẩu (§5), lưu ảnh CCCD (§6) |
| [supabase/email-templates/README.md](supabase/email-templates/README.md) | Mẫu email OTP của Supabase Auth |
| [BACKGROUND_CRON.md](BACKGROUND_CRON.md) | Hẹn giờ đăng chương, Supabase Cron, cron tự dừng khi rảnh |
| [ADMIN_TREASURY.md](ADMIN_TREASURY.md) | Thống kê ví, ngân quỹ, nhập sao kê CSV và đối soát |
| [MEDIA_EGRESS.md](MEDIA_EGRESS.md) | Route resize ảnh công khai `/api/media/public-image` |
| [CONTEST_DRY_RUN.md](CONTEST_DRY_RUN.md) | Chạy thử một mùa thi trên dev/staging |
| [scripts/game-storage/README.md](../scripts/game-storage/README.md) | Đóng gói tài nguyên game sự kiện |
| [python-service/README.md](../python-service/README.md) | Worker sinh nhiệm vụ (dự án riêng) |
| [public/fonts/covers/README.md](../public/fonts/covers/README.md) | Font dùng khi tạo bìa |

## 3. Plan triển khai và roadmap

| File | Nội dung |
|---|---|
| [web-feature-baseline-and-roadmap.md](web-feature-baseline-and-roadmap.md) | Hiện trạng tính năng web và hướng phát triển (mốc 25/09/2026) |
| [traffic-optimization-plan.md](traffic-optimization-plan.md) | Giảm tải Vercel/Supabase theo từng đợt |
| [chapter-editor-optimization-roadmap.md](chapter-editor-optimization-roadmap.md) | Tối ưu trình soạn chương |
| [event-archive-and-game-storage-plan.md](event-archive-and-game-storage-plan.md) | Lưu trữ sự kiện, kho tài nguyên game |
| [TODO_UPDATE_WEBSITE.md](TODO_UPDATE_WEBSITE.md) | Việc còn lại: payOS nạp/rút tự động, ngân quỹ giai đoạn sau |
| [mobile-implementation-plan.md](mobile-implementation-plan.md) | Plan app mobile (đang tạm dừng, chỉ làm web) |

## 4. Đặc tả và thiết kế tính năng

| File | Nội dung |
|---|---|
| [CONTEST_ENGINE_AUDIT_AND_PLAN.md](CONTEST_ENGINE_AUDIT_AND_PLAN.md) | Thiết kế hệ thống cuộc thi, các quyết định D1–D12 |
| [COMMUNITY_EVENTS.md](COMMUNITY_EVENTS.md) | Trang và luồng sự kiện cộng đồng |
| [zalopay-user-flow.md](zalopay-user-flow.md) | Luồng nạp/rút qua ZaloPay (tài liệu gửi đối tác) |

## 5. Báo cáo rà soát

| File | Nội dung |
|---|---|
| [security-review-2026-09-21.md](security-review-2026-09-21.md) | Rà soát bảo mật. F01 (callback rút tiền) và F03 (cookie không thu hồi) đã sửa ngày 15/12/2026; F03 cần chạy `migrations/20261215_profiles_sessions_valid_after.sql`. F04 (adapter stub) còn mở |
| [mobile-web-feature-audit.md](mobile-web-feature-audit.md) | Đối chiếu tính năng web và app (23/09/2026) |
