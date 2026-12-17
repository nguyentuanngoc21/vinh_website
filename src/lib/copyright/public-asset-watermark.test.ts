import sharp from "sharp";
import { describe, expect, it } from "vitest";
import { applyPublicAssetWatermark, PUBLIC_ASSET_MAX_EDGE } from "./public-asset-watermark";

describe("applyPublicAssetWatermark", () => {
  it("outputs a WebP capped at the max edge with the no-AI XMP", async () => {
    const source = await sharp({ create: { width: 5000, height: 3000, channels: 3, background: "#884422" } }).png().toBuffer();
    const out = await applyPublicAssetWatermark(source, "Hoạ sĩ thử");
    const meta = await sharp(out).metadata();
    expect(meta.format).toBe("webp");
    expect(Math.max(meta.width ?? 0, meta.height ?? 0)).toBe(PUBLIC_ASSET_MAX_EDGE);
    expect(meta.xmp?.toString()).toContain("Không sử dụng để huấn luyện mô hình AI");
    expect(meta.xmp?.toString()).toContain("Hoạ sĩ thử");
    expect(out.length).toBeLessThan(source.length);
  });

  it("never enlarges small images", async () => {
    const source = await sharp({ create: { width: 900, height: 600, channels: 4, background: "#00000000" } }).png().toBuffer();
    const meta = await sharp(await applyPublicAssetWatermark(source, "x")).metadata();
    expect(meta.width).toBe(900);
    expect(meta.hasAlpha).toBe(true);
  });
});
