const SUPABASE_URL = window.PENAFORT_SUPABASE_URL || "https://baaafhyjoytgkxiapizb.supabase.co";
    const SUPABASE_ANON_KEY = window.PENAFORT_SUPABASE_ANON_KEY || "";
    const TOKEN_KEY = "penafort_portal_token";

    const params = new URLSearchParams(location.search);
    const pinToken = params.get("pin_token");
    const pinMode = params.get("mode") || "reset";

    const alertBox = document.getElementById("alertBox");
    function showAlert(text, type = "ok") {
      alertBox.textContent = text;
      alertBox.className = `msg ${type}`;
      alertBox.classList.remove("hidden");
    }

    async function callPinApi(payload, bearerToken) {
      const headers = { "Content-Type": "application/json" };
      if (SUPABASE_ANON_KEY) headers.apikey = SUPABASE_ANON_KEY;
      if (bearerToken) headers.Authorization = `Bearer ${bearerToken}`;
      const res = await fetch(`${SUPABASE_URL}/functions/v1/manage-customer-pin`, {
        method: "POST",
        headers,
        body: JSON.stringify(payload),
      });
      const data = await res.json().catch(() => ({}));
      return { ok: res.ok && !!data.ok, data };
    }

    if (pinToken) {
      const card = document.getElementById("tokenPinCard");
      card.classList.remove("hidden");
      document.getElementById("tokenPinTitle").textContent =
        pinMode === "setup" ? "Set Up Your 6-Digit PIN" : "Reset Your 6-Digit PIN";

      document.getElementById("tokenPinForm").addEventListener("submit", async (e) => {
        e.preventDefault();
        const newPin = document.getElementById("tokenNewPin").value.trim();
        const confirmPin = document.getElementById("tokenConfirmPin").value.trim();
        const { ok, data } = await callPinApi({
          action: "consume_token",
          token: pinToken,
          new_pin: newPin,
          confirm_pin: confirmPin,
        });
        if (!ok) return showAlert(data.error || "Unable to update PIN.", "err");
        showAlert(data.message || "PIN updated. You can now sign in.", "ok");
        card.classList.add("hidden");
        history.replaceState({}, "", location.pathname);
      });
    }

    document.getElementById("pinLoginForm").addEventListener("submit", async (e) => {
      e.preventDefault();
      const identifier = document.getElementById("authIdentifier").value.trim();
      const pin = document.getElementById("authPin").value.trim();
      const { ok, data } = await callPinApi({ action: "login_pin", identifier, pin });
      if (!ok || !data.portal_token) return showAlert(data.error || "Sign-in failed.", "err");
      sessionStorage.setItem(TOKEN_KEY, data.portal_token);
      await loadDashboard(data.portal_token);
    });

    document.getElementById("signOutBtn").addEventListener("click", () => {
      sessionStorage.removeItem(TOKEN_KEY);
      location.reload();
    });

    async function loadDashboard(portalToken) {
      const { ok, data } = await callPinApi({ action: "portal_snapshot" }, portalToken);
      if (!ok || !data.snapshot) {
        sessionStorage.removeItem(TOKEN_KEY);
        return showAlert(data.error || "Session expired. Sign in again.", "err");
      }

      const snap = data.snapshot;
      const cust = snap.customer || {};
      document.getElementById("authCard").classList.add("hidden");
      document.getElementById("sessionActions").classList.remove("hidden");
      document.getElementById("dashboard").classList.remove("hidden");

      document.getElementById("pointsBalance").textContent = Number(cust.points_balance ?? 0).toLocaleString();
      document.getElementById("memberNumber").textContent = cust.customer_number || "—";

      const rows = [
        ["Name", cust.full_name || "—"],
        ["Email", cust.email || "—"],
        ["Phone", cust.phone || "—"],
        ["Status", cust.status || "active"],
      ];
      document.getElementById("profileRows").innerHTML = rows
        .map(([k, v]) => `<div class="meta-row"><span>${k}</span><strong>${v}</strong></div>`)
        .join("");

      const wallets = snap.wallets || [];
      document.getElementById("walletsBody").innerHTML = wallets.length
        ? wallets.map((w) => `<tr><td>${w.branch_id}</td><td>${w.points_balance ?? 0}</td><td>${(w.updated_at || "").slice(0, 10)}</td></tr>`).join("")
        : `<tr><td colspan="3">No branch wallets yet.</td></tr>`;

      const ledger = snap.ledger || [];
      document.getElementById("ledgerBody").innerHTML = ledger.length
        ? ledger.map((r) => {
            const pts = Number(r.points ?? r.delta ?? 0);
            const isCredit = pts >= 0;
            return `<tr><td>${(r.created_at || "").slice(0, 10)}</td><td><span class="pill ${isCredit ? "credit" : "debit"}">${isCredit ? "Credit" : "Deduction"}</span></td><td>${isCredit ? "+" : ""}${pts}</td><td>${r.notes || r.reason || ""}</td></tr>`;
          }).join("")
        : `<tr><td colspan="4">No ledger entries yet.</td></tr>`;

      const purchases = snap.purchases || [];
      document.getElementById("purchasesBody").innerHTML = purchases.length
        ? purchases.map((p) => `<tr><td>${(p.created_at || "").slice(0, 10)}</td><td style="font-family:monospace;">${p.reference || String(p.id || "").slice(0, 8)}</td><td>₦${Number(p.amount ?? p.total_amount ?? 0).toLocaleString()}</td><td>${p.status || "completed"}</td></tr>`).join("")
        : `<tr><td colspan="4">No purchases recorded yet.</td></tr>`;

      document.getElementById("changePinForm").onsubmit = async (e) => {
        e.preventDefault();
        const current_pin = document.getElementById("currentPin").value.trim();
        const new_pin = document.getElementById("newPin").value.trim();
        const confirm_pin = document.getElementById("confirmPin").value.trim();
        const res = await callPinApi({ action: "change_pin", current_pin, new_pin, confirm_pin }, portalToken);
        if (!res.ok) return showAlert(res.data.error || "PIN change failed.", "err");
        e.target.reset();
        showAlert(res.data.message || "PIN updated.", "ok");
      };

    }

    const existingToken = sessionStorage.getItem(TOKEN_KEY);
    if (existingToken) loadDashboard(existingToken);
