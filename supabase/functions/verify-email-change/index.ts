import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

serve(async (req) => {
  const url = new URL(req.url);
  const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};
  const token = (url.searchParams.get("token") || body.token || "").trim();

  if (!token || token.length < 16) {
    return json({ ok: false, error: "Invalid verification link. Existing email remains active." }, 400);
  }

  const admin = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
  );

  const { data: rows, error: verifyErr } = await admin.rpc("verify_email_change_token", {
    p_token: token,
  });

  if (verifyErr || !rows || rows.length === 0) {
    return json(
      {
        ok: false,
        error: verifyErr?.message || "Invalid, expired, or already completed email change request. Existing email remains active.",
      },
      400
    );
  }

  const reqRow = rows[0];
  if (!reqRow.auth_user_id || !reqRow.new_email) {
    return json({ ok: false, error: "Customer does not have a linked Auth account." }, 400);
  }

  const { error: authErr } = await admin.auth.admin.updateUserById(reqRow.auth_user_id, {
    email: reqRow.new_email,
    email_confirm: true,
  });

  if (authErr) {
    return json({ ok: false, error: `Could not update Auth email: ${authErr.message}` }, 500);
  }

  const { error: completeErr } = await admin.rpc("complete_customer_email_change", {
    p_token: token,
  });

  if (completeErr) {
    if (reqRow.old_email) {
      await admin.auth.admin.updateUserById(reqRow.auth_user_id, {
        email: reqRow.old_email,
        email_confirm: true,
      }).catch(() => {});
    }
    return json({ ok: false, error: `Could not complete email change: ${completeErr.message}` }, 500);
  }

  return json({
    ok: true,
    message: "Email address verified and updated successfully.",
    new_email: reqRow.new_email,
  });
});

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
