import { NextResponse } from "next/server";
import { createClient, createServiceRoleClient } from "@/lib/supabase/server";
import { setSessionCookie } from "@/lib/session";
import type { Session } from "@/lib/auth";
import { consumeRateLimits, getClientIp, rateLimitedResponse } from "@/lib/rate-limit";

/**
 * Step 3 of the reset flow: /dat-lai-mat-khau submits the new password here.
 *
 * Relies on the recovery session /api/auth/confirm already put in the sb-*
 * cookies — `createClient()` reads those automatically, so there's no token
 * in the request body, only the new password. If that cookie is missing or
 * expired, `updateUser` fails with "Auth session missing" and the user is
 * told to request a new link rather than silently doing nothing.
 *
 * On success this also (re)issues our own `vinh_session` cookie — same as
 * /api/auth/login — so the user lands back on the site fully signed in
 * instead of having to log in again right after resetting their password.
 */
export async function POST(request: Request) {
  const body = await request.json().catch(() => null);
  const password = typeof body?.password === "string" ? body.password : "";

  if (password.length < 8) {
    return NextResponse.json(
      { error: "Mật khẩu phải có ít nhất 8 ký tự." },
      { status: 400 }
    );
  }

  // Body không có email (chỉ dựa vào session phục hồi trong cookie sb-*),
  // nên chỉ giới hạn theo IP: 10 lượt/15 phút, tính mọi lượt hợp lệ về định
  // dạng. Limiter in-memory theo instance (xem lib/rate-limit.ts).
  const limited = consumeRateLimits([
    { key: `reset-password:ip:${getClientIp(request)}`, limit: 10, windowMs: 15 * 60_000 },
  ]);
  if (!limited.ok) {
    return rateLimitedResponse(
      "Bạn đã thử đặt lại mật khẩu quá nhiều lần. Vui lòng thử lại sau ít phút.",
      limited.retryAfterSec
    );
  }

  const supabase = await createClient();

  const { data: userData, error: updateError } = await supabase.auth.updateUser({ password });
  if (updateError || !userData.user) {
    // Logged, not surfaced verbatim: Supabase's message here can differ a
    // lot (missing session, weak/leaked password, rate limit, etc.) and
    // the generic copy below covers the common "link expired" case, but
    // check this log first when debugging a report of "reset button
    // errors" — don't assume expiry without confirming it here.
    console.error("[reset-password] updateUser failed:", updateError);
    return NextResponse.json(
      {
        error:
          updateError?.message ??
          "Liên kết đặt lại mật khẩu đã hết hạn hoặc không hợp lệ. Vui lòng yêu cầu gửi lại.",
      },
      { status: 401 }
    );
  }

  // Đặt lại mật khẩu = thu hồi mọi phiên cũ (người đặt lại thường là vì
  // nghi tài khoản bị chiếm): cookie vinh_session ký trước mốc này bị từ
  // chối (isSessionRevoked), refresh token Supabase ở thiết bị khác bị huỷ.
  // Mốc lấy theo đồng hồ server này, cùng đồng hồ ký cookie mới bên dưới.
  const service = createServiceRoleClient();
  const { error: revokeError } = await service
    .from("profiles")
    .update({ sessions_valid_after: new Date().toISOString() })
    .eq("id", userData.user.id);
  if (revokeError) console.error("[reset-password] revoking old sessions failed:", revokeError);
  const { error: signOutError } = await supabase.auth.signOut({ scope: "others" });
  if (signOutError) console.error("[reset-password] signOut(others) failed:", signOutError);

  // service-role — xem giải thích đầy đủ ở login/route.ts (bug thật: RLS
  // đôi khi không kịp nhận auth.uid() ngay trong cùng request vừa xác
  // thực xong, khiến profile/name/handle/role cùng lúc rơi về rỗng/"user").
  const { data: profile } = await service
    .from("profiles")
    .select("username, nickname, role")
    .eq("id", userData.user.id)
    .single();

  const session: Session = {
    email: userData.user.email!,
    name: profile?.nickname ?? "",
    handle: profile?.username ?? "",
    role: profile?.role ?? "user",
  };

  return setSessionCookie(NextResponse.json(session), session, true);
}
