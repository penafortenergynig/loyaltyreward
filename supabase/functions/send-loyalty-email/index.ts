import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { welcomeTemplate, emailChangeTemplate } from "../_shared/templates.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const brevoKey = Deno.env.get("BREVO_API_KEY") || "";
  const senderEmail = Deno.env.get("BREVO_SENDER_EMAIL") || "noreply@penafortenergy.com";
  const senderName = Deno.env.get("BREVO_SENDER_NAME") || "Penafort Loyalty";

  const admin = createClient(supabaseUrl, serviceKey);

  try {
    const body = await req.json();
    const action = body.action || "send";

    if (action === "retry_due") {
      const { data: dueRows } = await admin
        .from("email_outbox")
        .select("*")
        .in("status", ["pending", "failed"])
        .lte("next_attempt_at", new Date().toISOString())
        .limit(25);

      const results = [];
      for (const row of dueRows || []) {
        results.push(await deliverRow(admin, row, brevoKey, senderEmail, senderName));
      }
      return json({ ok: true, processed: results.length, results });
    }

    const authHeader = req.headers.get("Authorization") || "";
    const token = authHeader.replace(/^Bearer\s+/i, "");
    if (!token) return json({ ok: false, error: "Unauthorized" }, 401);

    const { data: userData, error: userErr } = await admin.auth.getUser(token);
    if (userErr || !userData?.user) return json({ ok: false, error: "Invalid session" }, 401);

    const { email_type, idempotency_key, recipient_email, customer_id, email_change_request_id, template_data = {} } = body;
    if (!email_type || !idempotency_key || !recipient_email) {
      return json({ ok: false, error: "Missing required fields" }, 400);
    }

    const safeData = { ...template_data };
    delete safeData.pin;
    delete safeData.password;
    delete safeData.raw_token;

    const subject =
      email_type === "customer_welcome"
        ? `Welcome to Penafort Loyalty (${safeData.customer_number || "Member"})`
        : "Verify your Penafort Loyalty email change";

    const { data: outboxId, error: enqueueErr } = await admin.rpc("enqueue_email_outbox", {
      p_idempotency_key: idempotency_key,
      p_email_type: email_type,
      p_recipient_email: recipient_email,
      p_customer_id: customer_id || null,
      p_email_change_request_id: email_change_request_id || null,
      p_subject: subject,
      p_template_data: safeData,
    });
    if (enqueueErr) return json({ ok: false, error: enqueueErr.message }, 500);

    const { data: row } = await admin.from("email_outbox").select("*").eq("id", outboxId).single();
    if (row.status === "sent") {
      return json({ ok: true, deduplicated: true, outbox_id: row.id, status: "sent" });
    }

    const delivery = await deliverRow(admin, row, brevoKey, senderEmail, senderName, template_data.verify_url);
    return json({ ok: delivery.status === "sent", outbox_id: row.id, ...delivery });
  } catch (err) {
    return json({ ok: false, error: String(err?.message || err) }, 500);
  }
});

async function deliverRow(
  admin: ReturnType<typeof createClient>,
  row: Record<string, unknown>,
  brevoKey: string,
  senderEmail: string,
  senderName: string,
  transientVerifyUrl?: string
) {
  const attempts = Number(row.attempts || 0) + 1;
  const maxAttempts = Number(row.max_attempts || 5);
  await admin.from("email_outbox").update({ status: "processing", attempts, updated_at: new Date().toISOString() }).eq("id", row.id);

  if (!brevoKey) {
    return markFailure(admin, row.id as string, attempts, maxAttempts, "BREVO_API_KEY not configured");
  }

  const tpl = (row.template_data || {}) as Record<string, string>;
  const htmlContent =
    row.email_type === "customer_welcome"
      ? welcomeTemplate({
          full_name: tpl.full_name || "",
          customer_number: tpl.customer_number || "",
          home_branch: tpl.home_branch || "",
        })
      : emailChangeTemplate({
          full_name: tpl.full_name || "",
          verify_url: transientVerifyUrl || tpl.verify_url || "",
          expires_in: tpl.expires_in || "24 hours",
        });

  const res = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: { "api-key": brevoKey, "content-type": "application/json" },
    body: JSON.stringify({
      sender: { email: senderEmail, name: senderName },
      to: [{ email: row.recipient_email, name: tpl.full_name || undefined }],
      subject: row.subject,
      htmlContent,
    }),
  });

  if (!res.ok) {
    const errText = await res.text();
    return markFailure(admin, row.id as string, attempts, maxAttempts, `Brevo ${res.status}: ${errText.slice(0, 300)}`);
  }

  const data = await res.json().catch(() => ({}));
  await admin
    .from("email_outbox")
    .update({
      status: "sent",
      provider_message_id: data.messageId || null,
      last_error: null,
      sent_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    })
    .eq("id", row.id);

  return { status: "sent", provider_message_id: data.messageId || null };
}

async function markFailure(
  admin: ReturnType<typeof createClient>,
  id: string,
  attempts: number,
  maxAttempts: number,
  errorMsg: string
) {
  const isDead = attempts >= maxAttempts;
  const backoffSec = Math.min(3600, 30 * Math.pow(2, attempts));
  await admin
    .from("email_outbox")
    .update({
      status: isDead ? "dead" : "failed",
      last_error: errorMsg,
      next_attempt_at: new Date(Date.now() + backoffSec * 1000).toISOString(),
      updated_at: new Date().toISOString(),
    })
    .eq("id", id);
  return { status: isDead ? "dead" : "failed", error: errorMsg };
}

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
