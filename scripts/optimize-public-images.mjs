// Chuyển ảnh PNG/JPG nặng trong các bucket CÔNG KHAI sang WebP (≤2400px),
// GHI ĐÈ ĐÚNG ĐƯỜNG DẪN CŨ — không đổi tên file nên không phải sửa database,
// URL công khai giữ nguyên. XMP "không cho AI huấn luyện" có sẵn trong file
// gốc được giữ lại (keepXmp), giống /api/media/public-image.
//
// Vì sao: route /api/media/public-image kéo NGUYÊN BẢN GỐC từ Supabase mỗi
// lần CDN của Vercel hụt cache (mỗi kích thước, mỗi vùng, và sau MỖI lần
// deploy). Bản gốc PNG 2–6 MB/ảnh làm Cached Egress vượt quota (12/2026).
// Upload mới đã được sửa để lưu WebP (src/lib/copyright/public-asset-watermark.ts);
// script này xử lý ảnh cũ.
//
// An toàn:
//   - Mặc định chỉ CHẠY THỬ (dry-run): in danh sách + ước tính, không ghi gì.
//   - --apply: trước khi ghi đè, sao lưu bản gốc sang bucket PRIVATE
//     `image-originals-backup` (đường dẫn `<bucket>/<path>`), rồi mới ghi đè.
//   - Chạy lại bao nhiêu lần cũng được: file đã là image/webp bị bỏ qua.
//   - Không đụng bucket private (identity-documents, order-deliverables...).
//
// Chạy (từ thư mục gốc repo, cần SUPABASE_SERVICE_ROLE_KEY trong .env.local):
//   node scripts/optimize-public-images.mjs                 # chạy thử
//   node scripts/optimize-public-images.mjs --apply         # ghi thật
//   node scripts/optimize-public-images.mjs --bucket=design-images --min-kb=500
//   node scripts/optimize-public-images.mjs --env=.env.prod   # dùng file env khác

import fs from "fs";
import { createClient } from "@supabase/supabase-js";
import sharp from "sharp";

const DEFAULT_BUCKETS = ["design-images", "event-banners", "contest-images", "avatars"];
const BACKUP_BUCKET = "image-originals-backup";
const MAX_EDGE = 2400;
const QUALITY = 82;
const CACHE_CONTROL = "31536000";
const CONCURRENCY = 3;
const CONVERTIBLE = new Set(["image/png", "image/jpeg"]);

function loadEnv(file) {
  if (!fs.existsSync(file)) return;
  for (const line of fs.readFileSync(file, "utf8").split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const idx = trimmed.indexOf("=");
    if (idx === -1) continue;
    const key = trimmed.slice(0, idx).trim();
    let val = trimmed.slice(idx + 1).trim();
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) val = val.slice(1, -1);
    if (!(key in process.env)) process.env[key] = val;
  }
}

const args = process.argv.slice(2);
const APPLY = args.includes("--apply");
const argValue = (name) => args.find((a) => a.startsWith(`--${name}=`))?.split("=").slice(1).join("=");
const buckets = argValue("bucket") ? argValue("bucket").split(",") : DEFAULT_BUCKETS;
const MIN_BYTES = Number(argValue("min-kb") ?? 300) * 1024;

const ENV_FILE = argValue("env") ?? ".env.local";
if (!fs.existsSync(ENV_FILE)) { console.error(`Không thấy file ${ENV_FILE}`); process.exit(1); }
loadEnv(ENV_FILE);
const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !key) {
  console.error("Thiếu NEXT_PUBLIC_SUPABASE_URL hoặc SUPABASE_SERVICE_ROLE_KEY trong .env.local");
  process.exit(1);
}
const supabase = createClient(url, key, { auth: { persistSession: false } });
const projectHost = (() => { try { return new URL(url).host; } catch { return url; } })();
const EXPECTED_REF = "jucctqgbutjfcupehmzc"; // vinh-production

const mb = (n) => (n / 1048576).toFixed(1) + " MB";

async function listAll(bucket, prefix = "") {
  const out = [];
  for (let offset = 0; ; offset += 1000) {
    const { data, error } = await supabase.storage.from(bucket).list(prefix, { limit: 1000, offset, sortBy: { column: "name", order: "asc" } });
    if (error) throw new Error(`list ${bucket}/${prefix}: ${error.message}`, { cause: error.originalError?.cause ?? error.cause ?? error.originalError });
    for (const entry of data) {
      const path = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.id === null) out.push(...(await listAll(bucket, path)));
      else out.push({ path, size: entry.metadata?.size ?? 0, mimetype: entry.metadata?.mimetype ?? "" });
    }
    if (data.length < 1000) break;
  }
  return out;
}

async function ensureBackupBucket() {
  const { data } = await supabase.storage.getBucket(BACKUP_BUCKET);
  if (data) {
    if (data.public) throw new Error(`Bucket ${BACKUP_BUCKET} đang PUBLIC — dừng lại để tránh lộ bản gốc.`);
    return;
  }
  const { error } = await supabase.storage.createBucket(BACKUP_BUCKET, { public: false });
  if (error && !/already exists/i.test(error.message)) throw new Error(`Tạo bucket backup thất bại: ${error.message}`);
}

async function processOne(bucket, file, stats) {
  const { data: blob, error: dlError } = await supabase.storage.from(bucket).download(file.path);
  if (dlError || !blob) { stats.failed.push(`${bucket}/${file.path}: tải về lỗi ${dlError?.message}`); return; }
  const original = Buffer.from(await blob.arrayBuffer());

  let optimized;
  try {
    optimized = await sharp(original, { limitInputPixels: 80_000_000 })
      .rotate()
      .resize({ width: MAX_EDGE, height: MAX_EDGE, fit: "inside", withoutEnlargement: true })
      .webp({ quality: QUALITY })
      .keepXmp()
      .toBuffer();
  } catch (err) {
    stats.failed.push(`${bucket}/${file.path}: chuyển đổi lỗi ${err.message}`);
    return;
  }
  if (optimized.length > original.length * 0.8) { stats.skippedNoGain++; return; }

  stats.before += original.length;
  stats.after += optimized.length;
  stats.converted++;
  console.log(`${APPLY ? "✔" : "·"} ${bucket}/${file.path}  ${mb(original.length)} → ${mb(optimized.length)}`);
  if (!APPLY) return;

  const backupPath = `${bucket}/${file.path}`;
  const { error: backupError } = await supabase.storage.from(BACKUP_BUCKET)
    .upload(backupPath, original, { contentType: file.mimetype || "application/octet-stream", upsert: false });
  if (backupError && !/exists|duplicate/i.test(backupError.message)) {
    stats.failed.push(`${backupPath}: sao lưu lỗi ${backupError.message} — KHÔNG ghi đè`);
    stats.converted--; stats.before -= original.length; stats.after -= optimized.length;
    return;
  }

  const { error: upError } = await supabase.storage.from(bucket)
    .update(file.path, optimized, { contentType: "image/webp", cacheControl: CACHE_CONTROL, upsert: true });
  if (upError) {
    stats.failed.push(`${bucket}/${file.path}: ghi đè lỗi ${upError.message} (bản gốc vẫn còn nguyên)`);
    stats.converted--; stats.before -= original.length; stats.after -= optimized.length;
  }
}

async function main() {
  console.log(APPLY ? "== GHI THẬT (--apply) ==" : "== CHẠY THỬ (không ghi gì; thêm --apply để ghi) ==");
  console.log(`Env: ${ENV_FILE} | Supabase: ${projectHost}`);
  if (!projectHost.startsWith(EXPECTED_REF)) console.log(`⚠ Đây KHÔNG phải project vinh-production (${EXPECTED_REF}.supabase.co).`);
  console.log(`Bucket: ${buckets.join(", ")} | chỉ xử lý PNG/JPG ≥ ${MIN_BYTES / 1024} KB\n`);
  if (APPLY) await ensureBackupBucket();

  const stats = { converted: 0, skippedNoGain: 0, before: 0, after: 0, failed: [] };
  for (const bucket of buckets) {
    const files = (await listAll(bucket)).filter((f) => CONVERTIBLE.has(f.mimetype) && f.size >= MIN_BYTES);
    console.log(`-- ${bucket}: ${files.length} file cần xử lý`);
    for (let i = 0; i < files.length; i += CONCURRENCY) {
      await Promise.all(files.slice(i, i + CONCURRENCY).map((f) => processOne(bucket, f, stats)));
    }
  }

  console.log(`\nĐã ${APPLY ? "chuyển" : "có thể chuyển"} ${stats.converted} file: ${mb(stats.before)} → ${mb(stats.after)} (tiết kiệm ${mb(stats.before - stats.after)})`);
  if (stats.skippedNoGain) console.log(`Bỏ qua ${stats.skippedNoGain} file vì WebP không nhỏ hơn đáng kể.`);
  if (stats.failed.length) {
    console.log(`\n${stats.failed.length} lỗi:`);
    for (const line of stats.failed) console.log("  ✖ " + line);
    process.exitCode = 1;
  }
  if (APPLY && stats.converted) console.log(`\nBản gốc đã sao lưu trong bucket private "${BACKUP_BUCKET}". Có thể xoá bucket đó sau khi kiểm tra web hiển thị ổn.`);
}

main().catch((err) => {
  console.error(err.message);
  if (err.cause) console.error("Nguyên nhân:", err.cause.code ?? "", err.cause.message ?? err.cause);
  process.exit(1);
});
