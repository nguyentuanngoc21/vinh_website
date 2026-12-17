# Kế hoạch lưu trữ sự kiện và tài nguyên game

Cập nhật: 01/12/2026. Trạng thái: source Vịnh đã push nhánh production tại commit 67c6231; người dùng xác nhận chạy migration/test và nghiệm thu event vào mục đã qua, không còn game. Hosting sau dọn còn 153 MB. Đang chuẩn bị kho tài nguyên/CDN, chưa thay đổi hosting ở bước này.

## Chuẩn bị tài nguyên độc lập nhà cung cấp

Đã có `scripts/game-storage/prepare_release.py` và hướng dẫn `scripts/game-storage/README.md`. Tool xuất đúng các asset được manifest tham chiếu, ảnh và StreamingAssets; tạo manifest checksum/HTTP metadata; không sao chép database hoặc secret. Sáu tests đã qua. Chạy trên gói room-keyboard local cho 39 asset: gzip 154927628 byte, identity 205081381 byte. Hai bộ xuất thử nằm trong `.tmp/game-storage/`, không commit asset lớn lên Git.

Người dùng hiện có Vercel nhưng chưa xác nhận Cloudflare hoặc Blob store. Đã phân biệt CDN website với kho tài nguyên riêng. Chưa chốt provider, chưa upload, chưa tích hợp resolver CDN vào backend game hoặc deploy cPanel. Xem README công cụ cho các bước runtime còn cần hoàn tất sau khi chọn provider.

## Đợt triển khai source Vịnh: lưu trữ event và gỡ Dino độc lập

Đã bổ sung nút lưu trữ/khôi phục dành cho admin, trường `archived_at`/`archived_by`, mục sự kiện đã qua, khóa nút đăng ký/chơi và từ chối cấp vé KNH khi đã lưu trữ hoặc hết giờ. Trang kỷ niệm giữ nguyên quy tắc published/hidden. Khôi phục bỏ chọn game, admin phải kiểm tra dịch vụ rồi gắn lại; event đã hết giờ vẫn không cấp vé cho tới khi lịch được chỉnh phù hợp. Người tổ chức không được tự ghi các trường lưu trữ qua API chỉnh nội dung.

Đã gỡ component/helper/API và tests Dino độc lập. Migration chuyển metadata event có `dino-run` sang KNH, giữ game khác và không nhân đôi KNH đã có. Metadata gốc giữ tại schema riêng `event_archive_private.retired_dino_metadata`, không cấp quyền cho anon/authenticated. Migration không tự lưu trữ event nào.

Thứ tự áp dụng:

1. Sao lưu database và kiểm thử staging. Chạy `migrations/20261201052453_archive_community_events_retire_standalone_dino.sql` trước khi deploy code Vịnh; bản cũ vẫn hoạt động với các cột mới.
2. Chạy `docs/supabase/tests/event_archive.test.sql` trên staging có profile fixture; script rollback dữ liệu test. Kiểm tra admin lưu trữ/khôi phục, owner không ghi đè trạng thái, public vẫn thấy trang đã lưu trữ và không thấy event hidden/draft.
3. Deploy code Vịnh; thử Guest/tài khoản vào KNH, kiểm tra event hết giờ bị từ chối và endpoint Dino cũ không còn. Chỉ chỉnh lịch/mở game khi thực sự muốn mở lại hoạt động.
4. Sau khi deploy, có thể bỏ các biến `DINO_GAME_URL`, `DINO_WEB_ORIGIN`, `DINO_GAME_TICKET_SECRET` khỏi môi trường Vịnh nếu còn; không bỏ biến KNH hoặc thành phần Dino trong EventHub.

Giới hạn hiện tại: khóa ở Vịnh ngăn cấp vé mới, không thu hồi vé đã cấp hoặc kết thúc phiên ba giờ đã mở trong EventHub. Chưa sửa backend cPanel, chưa có job sao lưu/dọn game hoặc chuyển CDN. Muốn đóng hoàn toàn dịch vụ dùng chung cần kết thúc/chờ các phiên và kiểm tra các event khác còn sử dụng trước khi dừng ứng dụng. Không coi nút lưu trữ là thao tác xóa tài nguyên hosting.

Migration đã được chạy trên PostgreSQL nhúng cô lập với fixture (bao gồm chạy lại, metadata backup/chuyển đổi, archive/restore và RLS trang lưu trữ). Chưa chạy trên Supabase staging/production; không tuyên bố đây là nghiệm thu hosting hoặc Supabase thật.

## Kết quả dọn hosting đã được người dùng xác nhận

Ngày 01/12/2026, người dùng đã dọn các build cũ không được `build.json` hiện tại tham chiếu và hoàn tất dọn dẹp hosting. Người dùng xác nhận website, event và game vẫn chạy bình thường; dung lượng hiển thị sau dọn còn **153 MB**, so với khoảng **905 MB** trước đó (giảm khoảng **752 MB** theo số hiển thị). Đây là kết quả do người dùng kiểm tra, chưa phải kiểm thử production tự động của agent.

Manifest production do người dùng cung cấp khớp bản room-keyboard local: loader `58442aeb141d`, data `bd3be2c4fad0`, framework `155c65ddee58`, wasm `55b53d65d7b5` (đều gzip). Nguyên nhân dung lượng lớn đã xác định là nhiều thế hệ build cùng tồn tại, gồm cả bộ chưa nén; không phải bằng chứng có hai ứng dụng Dino chạy độc lập.

Mốc 153 MB thay thế số ước tính dung lượng sau dọn. Việc gỡ Dino độc lập trên Vịnh, tính năng lưu trữ event và chuyển tài nguyên sang CDN vẫn chưa triển khai. Quy trình cập nhật tiếp theo phải quản lý release đang dùng, thời hạn giữ bản trước và dọn file hash cũ sau nghiệm thu; không chỉ giải nén ghi đè.

## Quyết định đã thống nhất

- Kỳ Nhân Hội là bộ game chính, bao gồm Dino tích hợp và backend phòng tương ứng.
- Gỡ tích hợp Dino độc lập khỏi Vịnh; không xóa Dino trong bộ Kỳ Nhân Hội.
- Event kết thúc được lưu trữ, giữ trang kỷ niệm và dữ liệu người chơi cần bảo toàn.
- Chuẩn triển khai lần sau: backend, phiên và SQLite trên cPanel; tài nguyên game công khai trên kho lưu trữ/CDN.
- Khi không còn event dùng bản game, chuyển bản phát hành sang kho lưu trữ và dọn bản phục vụ sau khi kiểm tra khả năng phục hồi.

## Bằng chứng và dung lượng

Nguồn khảo sát: `D:\DVKN-Workspace\dvkn-ky-nhan-hoi-webgl-feature-knh-unified-5games\Builds\Deploy`.
Mẫu giải nén được đo: `verify-room-keyboard-cpanel`. Đây là bản kiểm tra local, không phải phép đo hosting production.

| Thành phần mẫu | Số file | Dung lượng byte | Xử lý dự kiến |
| --- | ---: | ---: | --- |
| builds | 6 | 127308660 | Chuyển tài nguyên Unity sang CDN |
| portraits | 35 | 27620558 | Chuyển ảnh công khai sang CDN |
| public | 22 | 548252 | Giữ shell/bridge tại cPanel trước; tách tiếp nếu cần |
| data | 3 | 197576 | Dữ liệu kiểm tra local; không đại diện SQLite production |
| dino-core | 4 | 13563 | Giữ backend Dino tích hợp |

Build và portraits cộng 154929218 byte, khoảng 147,8 MiB. Đây là phần có thể đưa khỏi cPanel nếu không giữ bản sao tại chỗ. Chưa tính dependency, log, bản phát hành cũ, backup và database production. Không tính mục `node_modules` dạng liên kết thành dung lượng deployment thực tế.

ZIP đầy đủ `ky-nhan-hoi-room-keyboard-cpanel.zip`: 155473798 byte (khoảng 148,3 MiB). ZIP timeline khác: 155473598 byte. Không cộng các thư mục `verify-*` để suy ra dung lượng một deployment; chúng là nhiều bản kiểm tra local. Không mặc định patch ZIP là gói phục hồi đầy đủ.

`builds/unified/build.json` của mẫu trỏ tới:

- `Build/WebGL.58442aeb141d.loader.js.gz`
- `Build/WebGL.bd3be2c4fad0.data.gz`
- `Build/WebGL.155c65ddee58.framework.js.gz`
- `Build/WebGL.55b53d65d7b5.wasm.gz`

`server.mjs` đã trả MIME theo đuôi trước `.gz`, `Content-Encoding: gzip`, cache immutable một năm cho tên build có hash. `public/unified-player.mjs` đang đọc manifest và dùng URL tương đối; cần sửa resolver để hỗ trợ CDN. Tài liệu Vịnh nói build không nén không còn phản ánh mẫu này.

Passenger tham khảo: application root `/home/vinhcauchuyen/apps/game-event`, startup `app.cjs`, Node trong môi trường cPanel 24. Cần đối chiếu cấu hình đang chạy trước thao tác thật; không thay nguyên file `.htaccess` bằng mẫu.

## Kiến trúc đích và hợp đồng tài nguyên

Vịnh cấp vé KNH → iframe tại origin game cPanel → shell và API cùng origin game → loader/data/wasm/ảnh tải từ origin CDN.

Giữ shell, bridge, API và SQLite cùng origin game giúp duy trì luồng xác thực hiện có. Không di chuyển trang iframe sang CDN trong đợt đầu. Kho công khai chỉ chứa tài nguyên phát hành; backup SQLite, secret và hồ sơ người chơi nằm trong kho riêng tư.

### Đường dẫn và cấu hình dự kiến

- Prefix công khai: `/games/ky-nhan-hoi/releases/<release-id>/`.
- Release ID bất biến, duy nhất; không ghi đè file của bản đã phát hành.
- Manifest của release chứa asset base URL, loader/data/framework/wasm, StreamingAssets nếu có, phiên bản giao thức, kích thước và SHA-256 của file upload.
- Cấu hình backend dự kiến: `GAME_ASSET_BASE_URL`, `GAME_RELEASE_ID`, chế độ `local` hoặc `cdn`. Đây là thiết kế, chưa phải biến được code hỗ trợ.
- Resolver dùng `new URL(relativePath, assetBaseUrl)` có dấu `/` cuối, dùng chung cho loader và mọi tài nguyên; không nối chuỗi đường dẫn tùy tiện.
- Không chỉ sửa bốn URL Unity: kiểm kê portraits, catalog, StreamingAssets, font và các tải tài nguyên động.
- Giữ manifest và health metadata nhỏ tại cPanel. Điều kiện sẵn sàng hiện dựa vào file local (`built`/`unifiedReady`) phải được sửa để hoạt động khi đã gỡ build local.
- Không nhận asset origin tùy ý từ client/event; chỉ dùng cấu hình được quản trị kiểm soát.

### CORS, MIME, nén và cache

| Phạm vi | Hợp đồng dự kiến |
| --- | --- |
| CDN CORS | Cho GET/HEAD từ origin iframe game, không chỉ origin website Vịnh; thêm OPTIONS nếu provider cần preflight |
| Credentials | Asset công khai không mang cookie/token; không bật Allow-Credentials |
| Allow-Origin | Origin game được phép; nếu phản hồi động theo Origin, thêm Vary: Origin; cấu hình origin staging riêng |
| WASM gzip | Content-Type: application/wasm; Content-Encoding: gzip |
| Loader/framework gzip | Content-Type: application/javascript; Content-Encoding: gzip |
| Unity data gzip | Content-Type: application/octet-stream; Content-Encoding: gzip |
| JSON/ảnh/font | MIME theo định dạng thực tế; không gán gzip chỉ vì nằm trong cùng prefix |
| Asset bất biến | Cache-Control: public, max-age=31536000, immutable |
| Shell/manifest chọn release | no-cache hoặc no-store theo luồng; tránh giữ con trỏ release cũ |
| API vé/phiên/điểm | Cache-Control: no-store; CDN không cache API |

Không nén hai lần file `.gz`. Nếu dùng thương lượng nhiều encoding, cần cache key/Vary phù hợp; đợt đầu ưu tiên phục vụ đúng file gzip có sẵn. Upload metadata HTTP cùng file, không dựa vào suy đoán MIME `.gz` của provider.

Cập nhật CSP của trang game: cho đúng CDN trong `script-src`, `connect-src`, `img-src`, `font-src` khi thực sự cần; giữ `frame-ancestors` theo origin Vịnh. Rà mọi CSP do Node và hosting phát ra. Không thêm wildcard hoặc COOP/COEP tùy tiện; nếu build sau cần threads thì thiết kế và kiểm tra riêng khả năng nhúng, cross-origin isolation và CORP/CORS.

## Kế hoạch thực hiện

### 1. Chốt inventory và manifest

- [x] Kiểm tra gói Deploy và cấu hình HTTP local.
- [ ] Xác định ZIP đầy đủ + patch đang chạy thực tế bằng manifest/checksum, không đoán theo tên folder hoặc thời gian.
- [ ] Đo dung lượng production theo nhóm: release đang dùng, release cũ, database/WAL, log, backup, dependency.
- [ ] Liệt kê event → release dùng chung; chọn provider kho/CDN, domain, quyền truy cập và chính sách lưu giữ trước provisioning.
- [ ] Tạo manifest phát hành tái lập được; kiểm tra không đưa SQLite, secret hoặc dữ liệu test vào gói tài nguyên công khai.

### 2. Gỡ Dino độc lập ở Vịnh

- [ ] Rà component, registry, game definitions, route ticket, helper, tests, tài liệu và cấu hình Dino độc lập.
- [ ] Migration metadata idempotent: loại mục `dino-run` độc lập; bổ sung KNH khi cần và không tạo mục KNH trùng. Giữ các game khác, lưu danh sách event bị thay đổi để hoàn tác.
- [ ] Gỡ đường cấp vé độc lập và cập nhật giao diện; client cũ phải không mở được luồng Dino cũ.
- [ ] Giữ `EventHub/dino-core`, `event-dino-rooms.mjs`, scene và luồng Dino bên trong KNH.
- [ ] Chỉ dọn ứng dụng Dino production riêng nếu xác minh thực sự tồn tại, không còn ai dùng và có backup.

### 3. Lưu trữ event

- [ ] Dùng `archived_at`, `archived_by` để tách lưu trữ khỏi trạng thái xuất bản/ẩn; trang kỷ niệm vẫn tuân thủ quyền công khai và moderation.
- [ ] Tách danh sách đang hoạt động/đã qua, giữ URL và nội dung, tắt game/đăng ký khi lưu trữ.
- [ ] API từ chối vé mới cho event lưu trữ; rà cache công khai và quyền owner/admin khi chuyển trạng thái.
- [ ] Có bước kết thúc hoạt động riêng: event hết giờ ngừng cấp vé; xử lý rõ phiên đã cấp, phòng đang chơi và thời gian chờ đồng bộ trước khóa ghi cuối cùng.
- [ ] Không chỉ khóa phía Vịnh: game phải có trạng thái event tại backend hoặc cơ chế đồng bộ quản trị để chặn redeem/launch/room/ghi mới theo chính sách. Xác định cơ chế retry và trạng thái khi đồng bộ thất bại.
- [ ] Giữ điểm/thẻ tài khoản dùng chung; không xóa SQLite hoặc toàn bộ tài khoản theo event.
- [ ] Khôi phục event giữ quyền moderation; bật chơi là thao tác riêng sau khi kiểm tra release/backend.

### 4. Tách tài nguyên sang CDN

- [ ] Thay resolver và readiness trong source game; không chỉ sửa thư mục verify đã giải nén.
- [ ] Script đóng gói tách `backend-release`, `public-assets`, manifest; hỗ trợ local fallback khi phục hồi.
- [ ] Upload release và metadata HTTP, cập nhật CSP, thử staging trước đổi con trỏ release.
- [ ] Kiểm tra đủ năm game, Dino phòng, ảnh/thẻ, tài khoản/Guest và đồng bộ kết quả trên máy tính/điện thoại.
- [ ] Sau xác minh, gỡ build/portraits local không còn tham chiếu để thực sự tiết kiệm dung lượng cPanel.

### 5. Lưu trữ và phục hồi game

- [ ] Quản lý release riêng với event: một release có thể phục vụ nhiều event.
- [ ] Chỉ dọn khi không còn event hoạt động tham chiếu; kiểm tra lại ngay trước dọn, khóa thay đổi tham chiếu trong quá trình dọn.
- [ ] Khóa lượt mới → chờ/kết thúc phiên theo chính sách → sao lưu SQLite nhất quán → đóng gói → chuyển kho riêng tư → xác minh checksum và thử phục hồi → dọn bản phục vụ.
- [ ] Backup SQLite qua backup API/công cụ phù hợp hoặc dừng service trước sao chép; không copy riêng file `.sqlite` khi WAL còn thay đổi.
- [ ] Archive có source/backend, lockfile, asset manifest, database snapshot riêng, cấu hình mẫu không secret, runtime và hướng dẫn phục hồi. Secret giữ ở nơi riêng có kiểm soát truy cập.
- [ ] Theo dõi trạng thái pending/running/verified/failed/cleaned; retry an toàn, không xóa khi backup lỗi. Ghi dung lượng byte trước/sau thực tế.
- [ ] Phân biệt CDN đang phục vụ và kho lưu trữ: asset đã chuyển lớp cold storage có thể cần restore trước khi chơi lại; không trỏ game đang hoạt động vào bản chưa sẵn sàng.

## Runbook dùng lại game và thêm game mới

1. Chọn release có manifest, kiểm tra checksum và khả năng tương thích backend/runtime.
2. Phục hồi asset sang lớp phục vụ công khai nếu cần; xác minh CORS/MIME/encoding/cache thực tế.
3. Phục hồi backend/config; chỉ phục hồi database khi cần, không ghi đè dữ liệu người chơi mới bằng snapshot cũ.
4. Cấu hình origin game/CDN và quyền iframe; kiểm tra health/readiness và đầy đủ luồng vé → chơi → lưu → mở lại.
5. Gắn release vào event mới; chỉ mở chơi sau kiểm tra. Không nhân bản build chỉ vì có event mới.
6. Game mới áp dụng cùng hợp đồng release, manifest, asset base, cache và backup; yêu cầu engine khác được ghi rõ trong manifest/runbook.
7. Rollback bằng đổi con trỏ về release đã kiểm chứng và backend tương thích. Giữ bản trước tới khi nghiệm thu; không xóa asset còn được phiên đang mở dùng.

## Điều kiện nghiệm thu

- Event lưu trữ vẫn có trang kỷ niệm đúng quyền; không cấp vé hoặc mở phòng mới qua client cũ.
- Điểm/thẻ đã xác nhận vẫn còn; hành vi với phiên và hàng chờ offline được kiểm chứng.
- Không còn mục/API Dino độc lập; Dino trong KNH vẫn chạy.
- Trình duyệt tải tài nguyên Unity từ CDN, không còn phụ thuộc bản build local; không có lỗi CORS, CSP, MIME, gzip hoặc WASM.
- Kiểm tra GET/HEAD và response headers, tải cache lạnh/ấm, đổi release và rollback; thử năm game trên desktop/mobile, bao gồm phòng Dino.
- Gói archive phục hồi được trên môi trường tách biệt; checksum khớp và không rò dữ liệu riêng tư.
- Báo cáo dung lượng cPanel giảm thực tế sau dọn; không lấy kích thước ZIP làm số tiết kiệm.

## Giới hạn và việc cần chốt

Chưa truy cập cPanel hoặc đo database production; chưa chọn provider/CDN và chưa tạo tài nguyên trả phí. Các cấu hình mới nêu trên chưa được triển khai. Thư mục game ở ngoài workspace ghi hiện tại: khảo sát được nhưng chỉnh source cần quyền filesystem phù hợp. Repository Vịnh đang có thay đổi sẵn tại `src/components/events/games/ky-nhan-hoi.tsx`; giữ nguyên và đối chiếu khi bắt đầu sửa code. Trước viết code Next.js phải đọc guide tương ứng tại `node_modules/next/dist/docs/` theo AGENTS.md.
