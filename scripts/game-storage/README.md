# Chuẩn bị tài nguyên game cho kho lưu trữ/CDN

Công cụ hiện tại chỉ xuất file local. Không upload, đổi DNS, chỉnh cPanel hoặc xóa file nguồn.

## Xuất bản phát hành

Chạy tại repository Vịnh, dùng Python 3.9+:

```powershell
python scripts/game-storage/prepare_release.py --release "D:\DVKN-Workspace\dvkn-ky-nhan-hoi-webgl-feature-knh-unified-5games\Builds\Deploy\verify-room-keyboard-cpanel" --output ".tmp/game-storage/my-release-gzip" --release-id "my-release-gzip" --encoding gzip
```

`--release` là thư mục gói cPanel đã giải nén có `builds/unified/build.json`; không trỏ vào toàn bộ project Unity. `--output` phải là thư mục mới, nằm ngoài nguồn. Không ghi đè release đã xuất.

Chỉ bốn tài nguyên được manifest tham chiếu, StreamingAssets nếu có và ảnh portraits được xuất. Build hash cũ, database, WAL, secret, node_modules và log không được đóng gói. Thiếu file, đường dẫn vượt thư mục nguồn, định dạng chưa được duyệt hoặc gzip lỗi làm bước xuất thất bại. Chỉ coi gói hoàn chỉnh khi có `release.json` được ghi cuối cùng.

Đầu ra:

- `assets/unified/Build/...`, `assets/unified/StreamingAssets/...`, `assets/portraits/...`.
- `release.json`: release ID, đường dẫn, kích thước, SHA-256 và Content-Type/Content-Encoding/Cache-Control cho từng object.
- `build.local.json`: manifest nguồn để tham chiếu/rollback; không thay thế việc backup đầy đủ backend.
- Nếu cung cấp `--base-url https://<domain>/games/ky-nhan-hoi/releases/<release-id>/`: có thêm `build.cdn.json` trỏ tới URL tuyệt đối. Chưa có domain thì bỏ tùy chọn này.

Hai biến thể:

| Biến thể | Cách dùng |
| --- | --- |
| `--encoding gzip` | Giữ file gzip; nơi phục vụ phải trả đúng Content-Encoding: gzip cùng MIME gốc |
| `--encoding identity` | Giải nén bốn file Unity, bỏ `.gz` trong đường dẫn; dùng khi provider không cho thiết lập Content-Encoding tùy ý; cần kiểm thử delivery thực tế |

Không tự chọn gzip trên provider chưa kiểm chứng. `release.json` chứa metadata dự kiến, không tự cấu hình HTTP headers trên hosting. Cache dài hạn chỉ đúng khi upload vào prefix release bất biến. Không đưa file private vào bucket public.

## Phần runtime còn cần tích hợp

Chưa đưa `build.cdn.json` vào cPanel trước khi hoàn tất những việc sau:

1. Bộ tải `EventHub/public/unified-player.mjs` phải dùng `streamingAssetsUrl` trong manifest thay vì cố định `StreamingAssets`; fallback local được giữ.
2. Giữ `builds/unified/index.html` và manifest nhỏ tại cPanel. Readiness hiện dựa vào hai file này; xác minh sau khi chuyển tài nguyên lớn.
3. `/portraits/*` hiện được backend phục vụ local: cần đổi resolver hoặc redirect có kiểm soát sang prefix release, không chỉ upload ảnh lên CDN rồi xóa local.
4. Kiểm tra CORS từ origin `https://game.vinhcauchuyen.vn`, MIME, encoding, cache và mọi CSP của HTML/hosting. Với R2, cấu hình bucket CORS và metadata object; với Blob, kiểm tra response thực tế trước khi chọn biến thể.
5. Thử năm game và phòng Dino trên máy tính/điện thoại, đổi release và rollback trước khi dọn file cPanel.

Tool này không phải backup hoàn chỉnh: SQLite production, backend và secret phải được sao lưu riêng theo runbook. Không dùng database trong thư mục verify local để phục hồi dữ liệu người chơi thật.

## Kết quả kiểm tra local 01/12/2026

- Bộ room-keyboard: 39 asset, gzip **154927628 byte** (khoảng 147,8 MiB).
- Bản identity: 39 asset, **205081381 byte** (khoảng 195,6 MiB).
- Không cần rebuild Unity để xuất hai biến thể này. Chưa kiểm thử tải game từ provider thật.

```powershell
python -m unittest discover -s scripts/game-storage -p "test_*.py" -v
```

## Chọn nhà cung cấp

Vercel CDN là mạng phân phối cho website đang deploy; nó không tự lấy tài nguyên ở cPanel. Muốn lưu game trong hệ sinh thái Vercel cần Blob hoặc deployment static riêng. Blob tách biệt với deployment website và tính dung lượng/operations/data transfer theo hạn mức. Không mặc định việc website đã ở Vercel đồng nghĩa đã có Blob store.

R2 là một lựa chọn khác: có thể giữ gzip và metadata HTTP trong object storage, dùng custom domain cho cache production. Tài khoản Cloudflare và DNS là cấu hình riêng với Vercel; chưa kiểm chứng domain hiện ở nhà cung cấp nào. Không đổi nameserver khi chưa rà toàn bộ DNS hiện có.

Tài liệu chính thức đã đối chiếu ngày 01/12/2026:

- [Vercel Storage](https://vercel.com/docs/storage)
- [Vercel Blob pricing](https://vercel.com/docs/vercel-blob/usage-and-pricing)
- [Vercel Blob SDK options](https://vercel.com/docs/vercel-blob/using-blob-sdk)
- [R2 pricing](https://developers.cloudflare.com/r2/pricing/)
- [R2 public domains and cache](https://developers.cloudflare.com/r2/buckets/public-buckets/)
- [R2 CORS](https://developers.cloudflare.com/r2/buckets/cors/)

Chưa tạo store/bucket trả phí, upload asset hoặc thay đổi production. Chọn provider rồi mới bổ sung uploader và cấu hình runtime tương ứng.
