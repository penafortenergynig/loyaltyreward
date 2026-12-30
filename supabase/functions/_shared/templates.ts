export function layout(title: string, preheader: string, bodyHtml: string): string {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>${escapeHtml(title)}</title>
</head>
<body style="margin:0;padding:0;background:#f3f8f5;font-family:Arial,Helvetica,sans-serif;color:#06231a;">
  <span style="display:none;max-height:0;overflow:hidden;">${escapeHtml(preheader)}</span>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="padding:24px 12px;">
    <tr><td align="center">
      <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;background:#ffffff;border:1px solid #dcebe3;border-radius:14px;overflow:hidden;">
        <tr>
          <td style="background:#0b3d2a;padding:20px 24px;color:#ffffff;">
            <div style="font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:#b8f24a;font-weight:700;">Penafort Energy</div>
            <div style="font-size:20px;font-weight:700;margin-top:4px;">${escapeHtml(title)}</div>
          </td>
        </tr>
        <tr><td style="padding:24px;font-size:15px;line-height:1.55;">${bodyHtml}</td></tr>
        <tr>
          <td style="background:#eef6f1;padding:14px 24px;font-size:12px;color:#5d7568;">
            Penafort Loyalty · Iba, Village Bus Stop LASU-Iba Road &amp; Festac Town, Lagos
          </td>
        </tr>
      </table>
    </td></tr>
  </table>
</body>
</html>`;
}

export function welcomeTemplate(data: { full_name: string; customer_number: string; home_branch?: string }): string {
  return layout(
    "Welcome to Penafort Loyalty",
    `Your member ID is ${data.customer_number}`,
    `<p>Hello ${escapeHtml(data.full_name || "Valued Customer")},</p>
     <p>Your Penafort Loyalty membership is active. Present your member ID at checkout to earn and redeem branch rewards.</p>
     <p><strong>Customer ID:</strong> <span style="font-family:monospace;">${escapeHtml(data.customer_number)}</span><br/>
     <strong>Home Branch:</strong> ${escapeHtml(data.home_branch || "Penafort Energy")}</p>
     <p style="font-size:13px;color:#5d7568;">For your security, we never send your PIN or sign-in credentials by email.</p>`
  );
}

export function emailChangeTemplate(data: { full_name: string; verify_url: string; expires_in?: string }): string {
  return layout(
    "Verify Your New Email Address",
    "Confirm your Penafort Loyalty email change",
    `<p>Hello ${escapeHtml(data.full_name || "Customer")},</p>
     <p>A request was made to update the email address on your Penafort Loyalty profile.</p>
     <p style="margin:20px 0;">
       <a href="${escapeAttr(data.verify_url)}" style="background:#158a5f;color:#ffffff;text-decoration:none;padding:12px 20px;border-radius:8px;font-weight:700;display:inline-block;">Verify Email Address</a>
     </p>
     <p style="font-size:13px;color:#5d7568;">This link expires in ${escapeHtml(data.expires_in || "24 hours")}. If you did not request this change, your existing email remains active.</p>`
  );
}

function escapeHtml(s: string): string {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
}
function escapeAttr(s: string): string {
  return String(s).replace(/"/g, "&quot;");
}
