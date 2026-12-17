import sharp from "sharp";

/**
 * Nhúng XMP "không cho AI huấn luyện" vào ẢNH CÔNG KHAI (ảnh Thiết kế,
 * bìa truyện...) — khác `src/lib/orders/watermark.ts` (chỉ áp cho ảnh
 * minh hoạ GIAO RIÊNG cho 1 buyer trong đơn Kết nối, có watermark chữ
 * hiện rõ + gắn tên buyer/mã đơn để truy vết). Ở đây:
 *   - KHÔNG chèn hoạ tiết chữ đè lên ảnh — ảnh công khai (portfolio hoạ
 *     sĩ) cần giữ nguyên thẩm mỹ, không phải bản giao riêng cần đánh dấu
 *     "đây là bản xem trước".
 *   - Chỉ nhúng ẨN trong metadata XMP (không nhìn thấy khi xem ảnh bình
 *     thường) — ghi nhận người giữ quyền + tuyên bố không cho AI huấn
 *     luyện.
 *
 * LƯU Ý (như đã ghi ở orders/xmp.ts): đây là biện pháp KHAI BÁO/RĂN ĐE,
 * không phải DRM — công cụ scrape/train ảnh không bị bắt buộc phải đọc
 * trường này.
 *
 * Xuất WebP (không còn ép PNG như trước): sharp >= 0.34 ghi được XMP tuỳ ý
 * cho WebP qua withXmp() — cùng cách src/lib/chapter-background.ts đang
 * làm. Bản PNG full-size cũ nặng 2–6 MB/ảnh; mỗi lần CDN của Vercel hụt
 * cache, /api/media/public-image lại kéo nguyên bản gốc đó từ Supabase
 * Storage, khiến Cached Egress vượt quota (sự cố 12/2026). Giới hạn cạnh
 * dài PUBLIC_ASSET_MAX_EDGE vẫn đủ cho lightbox/zoom.
 */
export function buildPublicNoAiXmpPacket(rightsHolderLabel: string): string {
  const rights = `Tác phẩm của ${rightsHolderLabel} trên Vịnh. Không sử dụng để huấn luyện mô hình AI/máy học dưới bất kỳ hình thức nào.`;
  return `<?xpacket begin="﻿" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description rdf:about=""
      xmlns:xmpRights="http://ns.adobe.com/xap/1.0/rights/"
      xmlns:dc="http://purl.org/dc/elements/1.1/">
      <xmpRights:Marked>True</xmpRights:Marked>
      <xmpRights:UsageTerms>${rights}</xmpRights:UsageTerms>
      <dc:rights>No AI training. © ${rightsHolderLabel} via Vinh Cau Chuyen.</dc:rights>
    </rdf:Description>
  </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>`;
}

export const PUBLIC_ASSET_MAX_EDGE = 2400;
export const PUBLIC_ASSET_CONTENT_TYPE = "image/webp";
export const PUBLIC_ASSET_EXT = "webp";
/** Path is timestamped/unique per upload, so the object never changes: cache 1 year. */
export const PUBLIC_ASSET_CACHE_CONTROL = "31536000";
export const PUBLIC_ASSET_PROTECTION_METHOD = "xmp_webp";

export async function applyPublicAssetWatermark(original: Buffer, rightsHolderLabel: string): Promise<Buffer> {
  return sharp(original, { limitInputPixels: 80_000_000 })
    .rotate()
    .resize({ width: PUBLIC_ASSET_MAX_EDGE, height: PUBLIC_ASSET_MAX_EDGE, fit: "inside", withoutEnlargement: true })
    .webp({ quality: 82 })
    .withXmp(buildPublicNoAiXmpPacket(rightsHolderLabel))
    .toBuffer();
}
