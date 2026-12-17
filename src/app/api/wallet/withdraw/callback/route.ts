import { NextResponse } from "next/server";
import { createServiceRoleClient } from "@/lib/supabase/server";
import { WithdrawalService } from "@/lib/wallet/withdrawal-service";
import { getAuthedAdminId } from "@/lib/wallet/session";

/**
 * Chốt kết quả 1 lệnh rút (thành công / thất bại → hoàn token).
 *
 * Chưa có cổng chi trả, nên hiện chỉ admin được gọi (sau khi tự chuyển
 * khoản ngân hàng). Trước đây route không kiểm người gọi: chủ lệnh rút đã có
 * requestId (POST /api/wallet/withdraw trả về) nên tự gửi success:false được
 * — nhận tiền ngân hàng VÀ được hoàn token (docs/security-review-2026-09-21.md, F01).
 * Khi nối cổng chi trả thật: thay kiểm admin bằng xác minh chữ ký của cổng.
 *
 * Idempotent: mark_withdrawal_result() no-op nếu lệnh không còn 'processing'.
 */
export async function POST(request: Request) {
  const supabase = createServiceRoleClient();
  if (!(await getAuthedAdminId(supabase))) {
    return NextResponse.json({ error: "Không có quyền thực hiện thao tác này." }, { status: 403 });
  }

  const body = await request.json().catch(() => null);
  const requestId = typeof body?.requestId === "string" ? body.requestId : "";
  const success = body?.success === true;
  const gatewayRef = typeof body?.gatewayRef === "string" ? body.gatewayRef : undefined;
  const failureReason = typeof body?.failureReason === "string" ? body.failureReason : undefined;

  if (!requestId) {
    return NextResponse.json({ error: "Thiếu requestId." }, { status: 400 });
  }

  try {
    const updated = await WithdrawalService.handlePayoutResult(supabase, {
      requestId,
      success,
      gatewayRef,
      failureReason,
    });
    return NextResponse.json(updated);
  } catch (err) {
    console.error("[wallet] withdraw callback failed:", err);
    return NextResponse.json({ error: "Lỗi hệ thống. Vui lòng thử lại sau." }, { status: 500 });
  }
}
