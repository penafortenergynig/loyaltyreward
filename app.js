(function () {
  'use strict';

  if (!window.React || !window.ReactDOM || !window.htm || !window.supabase) {
    document.getElementById('root').innerHTML =
      '<div class="boot"><div class="boot-mark">P</div><p>Failed to load app libraries. Check your connection and refresh.</p></div>';
    return;
  }

  const { useState, useEffect, useMemo } = React;
  const html = window.htm.bind(React.createElement);

  const SUPABASE_URL = 'https://baaafhyjoytgkxiapizb.supabase.co';
  const SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJhYWFmaHlqb3l0Z2t4aWFwaXpiIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTg1NDY2NzAsImV4cCI6MjExNDEyMjY3MH0.yURkZEib0g2JdBKr8luQob7R2rDc3w0kmNbss_Bb8Zg';
  const supabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);

  const nf = new Intl.NumberFormat('en-NG', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const fmtNum = (v) => nf.format(Number(v || 0));
  const fmtDate = (v) => v ? new Intl.DateTimeFormat('en-NG', { timeZone: 'Africa/Lagos', dateStyle: 'medium', timeStyle: 'short' }).format(new Date(v)) : '—';
  const fmtDateOnly = (v) => v ? new Intl.DateTimeFormat('en-NG', { timeZone: 'Africa/Lagos', dateStyle: 'medium' }).format(new Date(v)) : '—';
  const toLocalInput = (d) => {
    const p = (n) => String(n).padStart(2, '0');
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + 'T' + p(d.getHours()) + ':' + p(d.getMinutes());
  };
  const errText = (e) => (e && e.message) ? e.message : String(e || 'Unknown error');

  /* ---------------- Icons ---------------- */
  const ICON_PATHS = {
    grid: ['M3 3h7v7H3z', 'M14 3h7v7h-7z', 'M3 14h7v7H3z', 'M14 14h7v7h-7z'],
    building: ['M4 21V7l8-4 8 4v14', 'M9 21v-6h6v6', 'M9 10h.01', 'M15 10h.01'],
    users: ['M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2', 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z', 'M23 21v-2a4 4 0 0 0-3-3.87', 'M16 3.13a4 4 0 0 1 0 7.75'],
    user: ['M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2', 'M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z'],
    receipt: ['M4 2v20l2-1 2 1 2-1 2 1 2-1 2 1 2-1 2 1V2l-2 1-2-1-2 1-2-1-2 1-2-1-2 1z', 'M8 7h8', 'M8 11h8', 'M8 15h5'],
    gift: ['M20 12v10H4V12', 'M2 7h20v5H2z', 'M12 22V7', 'M12 7H7.5a2.5 2.5 0 0 1 0-5C11 2 12 7 12 7z', 'M12 7h4.5a2.5 2.5 0 0 0 0-5C13 2 12 7 12 7z'],
    rotate: ['M3 12a9 9 0 1 0 3-6.7L3 8', 'M3 3v5h5'],
    sliders: ['M4 21v-7', 'M4 10V3', 'M12 21v-9', 'M12 8V3', 'M20 21v-5', 'M20 12V3', 'M1 14h6', 'M9 8h6', 'M17 16h6'],
    percent: ['M19 5L5 19', 'M6.5 9a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z', 'M17.5 20a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z'],
    chart: ['M3 3v18h18', 'M7 16l4-6 4 3 5-8'],
    cake: ['M20 21v-8H4v8', 'M4 13c0-2 2-3 4-3h8c2 0 4 1 4 3', 'M8 6v4', 'M12 4v6', 'M16 6v4'],
    shield: ['M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z', 'M9 12l2 2 4-4'],
    cog: ['M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z', 'M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z'],
    menu: ['M4 6h16', 'M4 12h16', 'M4 18h16']
  };

  function Icon({ name, size }) {
    const paths = ICON_PATHS[name] || ICON_PATHS.grid;
    const s = size || 18;
    return html`<svg className="icon" width=${s} height=${s} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      ${paths.map((d, i) => html`<path key=${i} d=${d} />`)}
    </svg>`;
  }

  /* ---------------- Money ---------------- */
  function Money({ value, signed }) {
    const n = Number(value || 0);
    const abs = fmtNum(Math.abs(n));
    const sign = n < 0 ? '−' : (signed && n > 0 ? '+' : '');
    const cls = 'money ' + (n < 0 ? 'money-neg' : (signed && n > 0 ? 'money-pos' : ''));
    return html`<span className=${cls}>
      <span className="money-sign">${sign}</span><span className="naira">₦</span><span className="money-num">${abs}</span>
    </span>`;
  }

  function Notice({ msg }) {
    if (!msg) return null;
    const cls = msg.type === 'ok' ? 'alert-ok' : msg.type === 'warn' ? 'alert-warn' : 'alert-err';
    return html`<div className=${'alert ' + cls}>${msg.text}</div>`;
  }

  function Boot({ text }) {
    return html`<div className="boot"><div className="boot-mark">P</div><p>${text}</p></div>`;
  }

  /* ---------------- Login ---------------- */
  function LoginPage({ onLogin }) {
    const [email, setEmail] = useState('');
    const [password, setPassword] = useState('');
    const [showPassword, setShowPassword] = useState(false);
    const [err, setErr] = useState('');
    const [busy, setBusy] = useState(false);

    async function submit(e) {
      e.preventDefault();
      setErr('');
      setBusy(true);
      const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
      if (error) {
        setErr(error.message);
        setBusy(false);
        return;
      }
      onLogin(data.user);
    }

    return html`<div className="auth-wrap">
      <section className="auth-art">
        <div className="auth-brand">
          <img className="penafort-logo-img" src="/assets/Penafort%20logo%20green%20(1).png" alt="Penafort Energy logo" />
          <div>
            <div style=${undefined} className="brand-name">Penafort Loyalty</div>
            <div className="brand-sub">Staff workspace</div>
          </div>
        </div>
        <div>
          <h1 className="auth-headline">Rewards that <span>travel</span> with every customer.</h1>
          <p className="auth-sub">Track member profiles, branch balances, receipts, and redemptions for Penafort Energy.</p>
          <div className="auth-pills">
            
          </div>
        </div>
        <div className="auth-foot">Penafort Energy · Staff Portal</div>
      </section>
      <section className="auth-side">
        <div className="auth-card">
          <h2>Staff sign in</h2>
          <p className="sub">Authorised Penafort personnel only.</p>
          <form onSubmit=${submit} className="stack">
            <div className="field">
              <label className="label">Email</label>
              <input className="input" type="email" value=${email} onChange=${(e) => setEmail(e.target.value)} placeholder="you@penafortenergy.com" required=${true} />
            </div>
            <div className="field">
              <label className="label">Password</label>
              <div style=${{ display: "flex", gap: "8px", alignItems: "center" }}>
                <input className="input" type=${showPassword ? "text" : "password"} value=${password} onChange=${(e) => setPassword(e.target.value)} placeholder="Your password" autoComplete="current-password" required=${true} />
                <button className="btn" type="button" onClick=${() => setShowPassword((v) => !v)} aria-pressed=${showPassword} aria-label=${showPassword ? "Hide password" : "Show password"}>${showPassword ? "Hide" : "Show"}</button>
              </div>
              <p className="muted" style=${{ marginTop: "8px", fontSize: "0.85rem" }}>Forgot your password? Contact the systems administrator to reset your account.</p>
            </div>
            ${err && html`<div className="alert alert-err">${err}</div>`}
            <button className="btn btn-primary btn-block" type="submit" disabled=${busy}>${busy ? 'Signing in…' : 'Sign in'}</button>
          </form>
          </div>
      </section>
    </div>`;
  }

  function Blocked({ title, message, user, onSignOut }) {
    return html`<div className="blocked">
      <div className="blocked-card">
        <div className="row" style=${undefined}>
          <img className="penafort-logo-img" src="/assets/Penafort%20logo%20green%20(1).png" alt="Penafort Energy logo" />
          <div>
            <div className="brand-name" style=${undefined}>Penafort Loyalty</div>
            <div className="brand-sub">Staff workspace</div>
          </div>
        </div>
        <h2 className="mt-16">${title}</h2>
        <p>${message}</p>
        <p className="mt-12 small muted">Signed in as <span className="mono">${user ? user.email : ''}</span></p>
        <div className="form-actions mt-16">
          <button className="btn btn-secondary" onClick=${onSignOut}>Sign out</button>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Navigation ---------------- */
  const NAV = [
    { id: 'overview', label: 'Overview', icon: 'grid', show: () => true },
    { id: 'branches', label: 'Branches', icon: 'building', show: (c) => c.has('branch.manage') || c.isOrgWide },
    { id: 'staff', label: 'Staff', icon: 'users', show: (c) => c.has('staff.manage') },
    { id: 'customers', label: 'Customers', icon: 'user', show: (c) => c.has('customer.view') || c.has('customer.register') },
    { id: 'purchases', label: 'Purchases', icon: 'receipt', show: (c) => c.has('purchase.record') || c.has('purchase.view') },
    { id: 'redemptions', label: 'Redemptions', icon: 'gift', show: (c) => c.has('redemption.view') || c.has('redemption.process') },
    { id: 'refunds', label: 'Refunds', icon: 'rotate', show: (c) => c.has('refund.view') || c.has('refund.process') },
    { id: 'adjustments', label: 'Adjustments & Reversals', icon: 'sliders', show: (c) => c.has('adjustment.view') || c.has('adjustment.create') || c.has('reversal.create') },
    { id: 'reward-settings', label: 'Reward Settings', icon: 'percent', show: (c) => c.has('reward_rate.manage') },
    { id: 'reports', label: 'Reports', icon: 'chart', show: (c) => c.has('report.view') },
    { id: 'crm', label: 'Birthday & CRM', icon: 'cake', show: (c) => c.has('crm.filter') || c.has('crm.export') },
    { id: 'audit', label: 'Audit Logs', icon: 'shield', show: (c) => c.has('audit.view') || c.isOrgWide },
    { id: 'settings', label: 'Settings', icon: 'cog', show: (c) => c.has('setting.manage') }
  ];

  /* ---------------- Customer Picker ---------------- */
  function CustomerPicker({ picked, onPick, label }) {
    const [q, setQ] = useState('');
    const [rows, setRows] = useState([]);
    const [err, setErr] = useState('');
    const [busy, setBusy] = useState(false);

    async function search(e) {
      if (e) e.preventDefault();
      if (q.trim().length < 2) {
        setErr('Type at least 2 characters');
        return;
      }
      setBusy(true);
      setErr('');
      const { data, error } = await supabase.rpc('search_customers', { p_query: q.trim() });
      if (error) setErr(error.message);
      else setRows(data || []);
      setBusy(false);
    }

    return html`<div className="picker">
      <label className="label">${label || 'Find customer'}</label>
      <div className="row gap-8">
        <input className="input" placeholder="Name, phone, email or customer number" value=${q}
          onChange=${(e) => setQ(e.target.value)}
          onKeyDown=${(e) => { if (e.key === 'Enter') { e.preventDefault(); search(); } }} />
        <button type="button" className="btn btn-secondary" onClick=${search} disabled=${busy}>${busy ? 'Searching…' : 'Search'}</button>
      </div>
      ${err && html`<div className="alert alert-err">${err}</div>`}
      ${rows.length > 0 && html`<div className="picker-results">
        ${rows.map((c) => html`<button type="button" key=${c.customer_id}
          className=${'picker-item' + (picked && picked.customer_id === c.customer_id ? ' picked' : '')}
          onClick=${() => onPick(c)}>
          <span><span className="mono">${c.customer_number}</span> · ${c.full_name}</span>
          <span className="picker-meta">${c.phone} · ${c.home_branch_name}</span>
        </button>`)}
      </div>`}
      ${picked && html`<div className="picked-box">Selected: <b>${picked.full_name}</b> · <span className="mono">${picked.customer_number}</span> · Home branch: ${picked.home_branch_name}</div>`}
    </div>`;
  }

  /* ---------------- Overview ---------------- */
  function OverviewTab({ ctx }) {
    const [m, setM] = useState(null);
    const [err, setErr] = useState('');
    const [recon, setRecon] = useState(null);
    const [busy, setBusy] = useState(true);

    async function load() {
      setBusy(true);
      setErr('');
      const { data, error } = await supabase.rpc('get_dashboard_metrics');
      if (error) setErr(error.message);
      else setM(data || {});
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    async function runRecon() {
      setRecon(null);
      const { data, error } = await supabase.rpc('reconcile_wallet_balances');
      if (error) setRecon({ error: error.message });
      else setRecon({ count: (data || []).length, rows: data || [] });
    }

    const hr = new Date().getHours();
    const greet = hr < 12 ? 'Good morning' : hr < 17 ? 'Good afternoon' : 'Good evening';
    const first = (ctx.full_name || '').split(/\s+/)[0] || 'there';
    const today = new Intl.DateTimeFormat('en-NG', { timeZone: 'Africa/Lagos', weekday: 'long', day: 'numeric', month: 'long' }).format(new Date());
    const metrics = m || {};
    const discrepancies = metrics.discrepancies;

    return html`<div>
      <section className="hero">
        <div className="hero-inner">
          <div className="hero-eyebrow">${today}</div>
          <h1 className="hero-title">${greet}, ${first}.</h1>
          
          <div className="hero-stats">
            <div className="hero-stat"><div className="hero-stat-label">Branches</div><div className="hero-stat-value">${busy ? '—' : Number(metrics.branches || 0).toLocaleString()}</div></div>
            <div className="hero-stat"><div className="hero-stat-label">Customers</div><div className="hero-stat-value">${busy ? '—' : Number(metrics.customers || 0).toLocaleString()}</div></div>
            <div className="hero-stat"><div className="hero-stat-label">Purchases</div><div className="hero-stat-value">${busy ? '—' : Number(metrics.purchases || 0).toLocaleString()}</div></div>
            <div className="hero-stat"><div className="hero-stat-label">Wallet liability</div><div className="hero-stat-value">${busy ? '—' : html`<${Money} value=${metrics.wallet_liability || 0} />`}</div></div>
          </div>
        </div>
      </section>

      ${err && html`<${Notice} msg=${{ type: 'err', text: err }} />`}

      <div className="grid grid-3">
        <div className="stat">
          <div className="stat-top"><span className="stat-label">Purchase value</span><span className="stat-icon"><${Icon} name="receipt" size=${16} /></span></div>
          <div className="stat-value">${busy ? '—' : html`<${Money} value=${metrics.purchase_value || 0} />`}</div>
          <div className="stat-foot">Gross recorded purchases</div>
        </div>
        <div className="stat">
          <div className="stat-top"><span className="stat-label">Purchase rewards issued</span><span className="stat-icon"><${Icon} name="gift" size=${16} /></span></div>
          <div className="stat-value">${busy ? '—' : html`<${Money} value=${metrics.rewards_issued || 0} />`}</div>
          <div className="stat-foot">Ledger purchase credits</div>
        </div>
        <div className="stat">
          <div className="stat-top"><span className="stat-label">Purchase rewards redeemed</span><span className="stat-icon"><${Icon} name="rotate" size=${16} /></span></div>
          <div className="stat-value">${busy ? '—' : html`<${Money} value=${metrics.rewards_redeemed || 0} />`}</div>
          <div className="stat-foot">Ledger redemption debits</div>
        </div>
      </div>

      <div className="card card-pad mt-16">
        <div className="card-title-row">
          <div>
            <h3 className="card-title">Ledger breakdown</h3>
            <p className="card-sub">Credits and debits from reward ledger transactions that sum to net wallet balance.</p>
          </div>
          <div className="mono small">Net: ${busy ? '—' : html`<${Money} value=${metrics.ledger_net || 0} signed=${true} />`}</div>
        </div>
        <div className="grid grid-3">
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Purchase credits</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${Number(metrics.rewards_issued || 0)} signed=${true} />`}</div>
            <div className="stat-foot">Earned from recorded purchases</div>
          </div>
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Manual adjustment credits</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${Number(metrics.manual_adjustment_credits || 0)} signed=${true} />`}</div>
            <div className="stat-foot">Positive manual corrections</div>
          </div>
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Purchase redemptions</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${-Math.abs(Number(metrics.rewards_redeemed || 0))} signed=${true} />`}</div>
            <div className="stat-foot">Redeemed at checkout</div>
          </div>
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Refunds</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${Number(metrics.purchase_refunds || 0)} signed=${true} />`}</div>
            <div className="stat-foot">Clawed back from refunds</div>
          </div>
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Manual adjustment debits</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${Number(metrics.manual_adjustment_debits || 0)} signed=${true} />`}</div>
            <div className="stat-foot">Negative manual corrections</div>
          </div>
          <div className="stat">
            <div className="stat-top"><span className="stat-label">Reversals</span></div>
            <div className="stat-value">${busy ? '—' : html`<${Money} value=${Number(metrics.reversals || 0)} signed=${true} />`}</div>
            <div className="stat-foot">Compensating ledger reversals</div>
          </div>
        </div>
      </div>

      <div className="card card-pad mt-16">
        <div className="card-title-row">
          <div>
            <h3 className="card-title">Ledger reconciliation</h3>
            <p className="card-sub">Compares branch wallet projections against the sum of reward ledger transactions.</p>
          </div>
          ${ctx.has('wallet.reconcile') && html`<button className="btn btn-primary btn-sm" onClick=${runRecon}>Run check</button>`}
        </div>
        ${!ctx.has('wallet.reconcile') && html`<p className="muted small">Your role can view dashboard metrics but cannot run reconciliation.</p>`}
        ${discrepancies != null && html`<div className=${'recon ' + (Number(discrepancies) === 0 ? 'recon-ok' : 'recon-bad')}>
          ${Number(discrepancies) === 0 ? 'Healthy — wallet projections match the ledger.' : String(discrepancies) + ' discrepancy row(s) found.'}
        </div>`}
        ${recon && (recon.error ? html`<div className="alert alert-err mt-12">${recon.error}</div>` : (recon.count === 0 ? html`<div className="recon recon-ok mt-12">Healthy — zero discrepancies.</div>` : html`<div className="mt-12"><div className="recon recon-bad">${recon.count} discrepancy row(s)</div><pre className="pre mt-12">${JSON.stringify(recon.rows, null, 2)}</pre></div>`))}
      </div>
    </div>`;
  }

  /* ---------------- Branches ---------------- */
  function BranchesTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [rates, setRates] = useState([]);
    const [form, setForm] = useState({ code: '', name: '', address: '', phone: '', email: '' });
    const [rateForm, setRateForm] = useState({ branch_id: '', rate_percent: '2', reason: '' });
    const [msg, setMsg] = useState(null);
    const [busy, setBusy] = useState(false);

    async function load() {
      setBusy(true);
      const [b, r] = await Promise.all([
        supabase.from('branches').select('*').order('created_at', { ascending: false }),
        supabase.from('branch_reward_settings').select('*').order('effective_from', { ascending: false })
      ]);
      if (b.error) setMsg({ type: 'err', text: b.error.message });
      else setBranches(b.data || []);
      if (!r.error) setRates(r.data || []);
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    async function createBranch(e) {
      e.preventDefault();
      setMsg(null);
      const { error } = await supabase.from('branches').insert({
        code: form.code.trim().toUpperCase(),
        name: form.name.trim(),
        address: form.address.trim(),
        phone: form.phone.trim() || null,
        email: form.email.trim() || null,
        status: 'active'
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setForm({ code: '', name: '', address: '', phone: '', email: '' });
      setMsg({ type: 'ok', text: 'Branch created.' });
      load();
    }

    async function setRate(e) {
      e.preventDefault();
      setMsg(null);
      const { error } = await supabase.rpc('set_branch_reward_rate', {
        p_branch_id: rateForm.branch_id,
        p_rate_percent: Number(rateForm.rate_percent),
        p_effective_from: new Date().toISOString(),
        p_reason: rateForm.reason.trim()
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setRateForm({ branch_id: '', rate_percent: '2', reason: '' });
      setMsg({ type: 'ok', text: 'Reward rate updated. Historical purchases remain unchanged.' });
      load();
    }

    const currentRate = (id) => {
      const r = rates.find((x) => x.branch_id === id && !x.effective_to);
      return r ? r.rate_percent : null;
    };
    const activeBranches = branches.filter((b) => b.status === 'active');

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="grid grid-2">
        ${ctx.has('branch.manage') ? html`<div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Create branch</h3><p className="card-sub">Branch codes are unique and never reused.</p></div></div>
          <form onSubmit=${createBranch} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Branch code</label><input className="input" placeholder="e.g. IBA" value=${form.code} onChange=${(e) => setForm({ ...form, code: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Branch name</label><input className="input" placeholder="e.g. Penafort Iba" value=${form.name} onChange=${(e) => setForm({ ...form, name: e.target.value })} required=${true} /></div>
            </div>
            <div className="field"><label className="label">Address</label><input className="input" placeholder="Physical address" value=${form.address} onChange=${(e) => setForm({ ...form, address: e.target.value })} required=${true} /></div>
            <div className="form-grid">
              <div className="field"><label className="label">Phone (optional)</label><input className="input" value=${form.phone} onChange=${(e) => setForm({ ...form, phone: e.target.value })} /></div>
              <div className="field"><label className="label">Email (optional)</label><input className="input" value=${form.email} onChange=${(e) => setForm({ ...form, email: e.target.value })} /></div>
            </div>
            <div className="form-actions"><button className="btn btn-primary">Create branch</button></div>
          </form>
        </div>` : html`<div className="card card-pad"><h3 className="card-title">Branches</h3><p className="card-sub">Your role can view branches but not create them.</p></div>`}

        ${ctx.has('reward_rate.manage') ? html`<div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Set branch reward rate</h3><p className="card-sub">Effective-dated. Changing a rate never recalculates historical purchases.</p></div></div>
          <form onSubmit=${setRate} className="stack">
            <div className="field"><label className="label">Branch</label>
              <select className="select" value=${rateForm.branch_id} onChange=${(e) => setRateForm({ ...rateForm, branch_id: e.target.value })} required=${true}>
                <option value="">Select branch…</option>
                ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
              </select>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">Rate %</label><input className="input" type="number" step="0.01" min="0" max="100" value=${rateForm.rate_percent} onChange=${(e) => setRateForm({ ...rateForm, rate_percent: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Reason</label><input className="input" value=${rateForm.reason} onChange=${(e) => setRateForm({ ...rateForm, reason: e.target.value })} required=${true} /></div>
            </div>
            <div className="form-actions"><button className="btn btn-primary">Save rate</button></div>
          </form>
        </div>` : html`<div className="card card-pad"><h3 className="card-title">Reward rates</h3><p className="card-sub">Your role cannot configure reward rates.</p></div>`}
      </div>

      <div className="card mt-16">
        <div className="card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Branch list</h3><p className="card-sub">${busy ? 'Loading…' : branches.length + ' branch(es) visible to your scope'}</p></div></div>
        </div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>Code</th><th>Name</th><th>Status</th><th>Current rate</th><th>Created</th></tr></thead>
            <tbody>
              ${branches.map((b) => html`<tr key=${b.id}>
                <td className="mono">${b.code}</td>
                <td>${b.name}</td>
                <td><span className=${'badge ' + (b.status === 'active' ? 'badge-green' : 'badge-gray')}>${b.status}</span></td>
                <td>${currentRate(b.id) != null ? currentRate(b.id) + '%' : html`<span className="muted">Not set</span>`}</td>
                <td>${fmtDate(b.created_at)}</td>
              </tr>`)}
              ${branches.length === 0 && html`<tr><td colSpan="5" className="muted">No branches visible.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Staff ---------------- */
  function StaffTab({ ctx }) {
    const [staff, setStaff] = useState([]);
    const [roles, setRoles] = useState([]);
    const [branches, setBranches] = useState([]);
    const [msg, setMsg] = useState(null);
    const [form, setForm] = useState({ email: '', employee_id: '', full_name: '', phone: '', role_code: '', branch_id: '' });
    const [change, setChange] = useState({ staff_id: '', staff_label: '', role_code: '', branch_id: '', reason: '' });
    const [busy, setBusy] = useState(false);

    async function load() {
      setBusy(true);
      const [s, r, b] = await Promise.all([
        supabase.from('staff_profiles').select('id,employee_id,full_name,work_email,phone,status,created_at, staff_role_assignments(role_id,branch_id,ended_at,roles(code,name,branch_scope),branches(name,code))').order('created_at', { ascending: false }),
        supabase.from('roles').select('id,code,name,branch_scope').order('name'),
        supabase.from('branches').select('id,code,name,status').order('name')
      ]);
      if (s.error) setMsg({ type: 'err', text: s.error.message });
      else setStaff(s.data || []);
      if (!r.error) setRoles(r.data || []);
      if (!b.error) setBranches(b.data || []);
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    const activeBranches = branches.filter((b) => b.status === 'active');
    const selectedRole = (code) => roles.find((r) => r.code === code);
    const branchName = (id) => {
      const b = branches.find((x) => x.id === id);
      return b ? b.code + ' — ' + b.name : '';
    };

    async function createStaff(e) {
      e.preventDefault();
      setMsg(null);
      const role = selectedRole(form.role_code);
      const branchId = form.branch_id || null;
      if (role && role.branch_scope === 'org_wide' && branchId) {
        return setMsg({ type: 'err', text: 'This role is organisation-wide and must not have a branch.' });
      }
      if (role && role.branch_scope === 'branch_required' && !branchId) {
        return setMsg({ type: 'err', text: 'This role requires a branch.' });
      }
      const { data: { session }, error: sessionErr } = await supabase.auth.getSession();
      if (sessionErr || !session?.access_token) {
        return setMsg({ type: 'err', text: 'Session expired. Please sign in again.' });
      }
      const res = await fetch(`${SUPABASE_URL}/functions/v1/admin-create-staff`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'apikey': SUPABASE_ANON_KEY,
          'Authorization': `Bearer ${session.access_token}`
        },
        body: JSON.stringify({
          email: form.email.trim(),
          employee_id: form.employee_id.trim(),
          full_name: form.full_name.trim(),
          phone: form.phone.trim() || null,
          role_code: form.role_code,
          branch_id: branchId,
          reason: 'Staff profile created from Staff tab',
          provision_auth: true
        })
      });
      const payload = await res.json().catch(() => ({}));
      if (!res.ok || payload?.ok === false) {
        return setMsg({ type: 'err', text: payload?.error || `Staff provisioning failed (${res.status}).` });
      }
      setMsg({ type: 'ok', text: 'Staff profile created and role assigned.' });
      setForm({ email: '', employee_id: '', full_name: '', phone: '', role_code: '', branch_id: '' });
      load();
    }

    async function assignRole(e) {
      e.preventDefault();
      setMsg(null);
      if (!change.staff_id) return setMsg({ type: 'err', text: 'Select a staff member first.' });
      const role = selectedRole(change.role_code);
      const branchId = change.branch_id || null;
      if (role && role.branch_scope === 'org_wide' && branchId) {
        return setMsg({ type: 'err', text: 'This role is organisation-wide and must not have a branch.' });
      }
      if (role && role.branch_scope === 'branch_required' && !branchId) {
        return setMsg({ type: 'err', text: 'This role requires a branch.' });
      }
      const { error } = await supabase.rpc('assign_staff_role', {
        p_staff_id: change.staff_id,
        p_role_code: change.role_code,
        p_branch_id: branchId,
        p_reason: change.reason.trim()
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Role assignment updated. Previous role preserved in history.' });
      setChange({ staff_id: '', staff_label: '', role_code: '', branch_id: '', reason: '' });
      load();
    }

    function pickForChange(s) {
      setChange({ ...change, staff_id: s.id, staff_label: s.full_name + ' (' + s.employee_id + ')' });
    }

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="card card-pad mb-12">
        <div className="side-note">
          <b>Single-step staff onboarding:</b> entering a work email automatically provisions/invites the login and creates the staff profile and role. Staff set their own password via Supabase Auth; administrators never see it.
        </div>
      </div>

      <div className="grid grid-2">
        <div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Add staff profile</h3><p className="card-sub">Provisions Auth access (if needed) and assigns a staff role.</p></div></div>
          <form onSubmit=${createStaff} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Work email</label><input className="input" type="email" value=${form.email} onChange=${(e) => setForm({ ...form, email: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Employee ID</label><input className="input" value=${form.employee_id} onChange=${(e) => setForm({ ...form, employee_id: e.target.value })} required=${true} /></div>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">Full name</label><input className="input" value=${form.full_name} onChange=${(e) => setForm({ ...form, full_name: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Phone</label><input className="input" value=${form.phone} onChange=${(e) => setForm({ ...form, phone: e.target.value })} /></div>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">Role</label>
                <select className="select" value=${form.role_code} onChange=${(e) => setForm({ ...form, role_code: e.target.value })} required=${true}>
                  <option value="">Select role…</option>
                  ${roles.map((r) => html`<option key=${r.id} value=${r.code}>${r.name} (${r.branch_scope})</option>`)}
                </select>
              </div>
              <div className="field"><label className="label">Branch (if branch-scoped)</label>
                <select className="select" value=${form.branch_id} onChange=${(e) => setForm({ ...form, branch_id: e.target.value })}>
                  <option value="">All branches (if allowed)</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
            </div>
            <div className="form-actions"><button className="btn btn-primary">Create staff profile</button></div>
          </form>
        </div>

        <div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Change staff role</h3><p className="card-sub">One active role per staff member; previous roles retained in history. You cannot change your own role.</p></div></div>
          <form onSubmit=${assignRole} className="stack">
            <div className="field"><label className="label">Staff member</label>
              <select className="select" value=${change.staff_id} onChange=${(e) => { const s = staff.find((x) => x.id === e.target.value); setChange({ ...change, staff_id: e.target.value, staff_label: s ? s.full_name + ' (' + s.employee_id + ')' : '' }); }} required=${true}>
                <option value="">Select staff…</option>
                ${staff.filter((s) => s.id !== ctx.id).map((s) => html`<option key=${s.id} value=${s.id}>${s.full_name} — ${s.employee_id}</option>`)}
              </select>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">New role</label>
                <select className="select" value=${change.role_code} onChange=${(e) => setChange({ ...change, role_code: e.target.value })} required=${true}>
                  <option value="">Select role…</option>
                  ${roles.map((r) => html`<option key=${r.id} value=${r.code}>${r.name} (${r.branch_scope})</option>`)}
                </select>
              </div>
              <div className="field"><label className="label">Branch</label>
                <select className="select" value=${change.branch_id} onChange=${(e) => setChange({ ...change, branch_id: e.target.value })}>
                  <option value="">All branches (if allowed)</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
            </div>
            <div className="field"><label className="label">Reason</label><input className="input" value=${change.reason} onChange=${(e) => setChange({ ...change, reason: e.target.value })} required=${true} /></div>
            <div className="form-actions"><button className="btn btn-primary">Update role</button></div>
          </form>
        </div>
      </div>

      <div className="card mt-16">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Staff directory</h3><p className="card-sub">${busy ? 'Loading…' : staff.length + ' staff profile(s)'}</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>Employee</th><th>Name</th><th>Email</th><th>Status</th><th>Current role</th><th>Branch</th><th></th></tr></thead>
            <tbody>
              ${staff.map((s) => {
                const a = (s.staff_role_assignments || []).find((x) => !x.ended_at);
                return html`<tr key=${s.id}>
                  <td className="mono">${s.employee_id}</td>
                  <td>${s.full_name}</td>
                  <td>${s.work_email}</td>
                  <td><span className=${'badge ' + (s.status === 'active' ? 'badge-green' : 'badge-gray')}>${s.status}</span></td>
                  <td>${a && a.roles ? a.roles.name : html`<span className="muted">No active role</span>`}</td>
                  <td>${a ? branchName(a.branch_id) : '—'}</td>
                  <td>${s.id !== ctx.id && html`<button className="btn btn-secondary btn-sm" onClick=${() => pickForChange(s)}>Change</button>`}</td>
                </tr>`;
              })}
              ${staff.length === 0 && html`<tr><td colSpan="7" className="muted">No staff profiles.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Customers ---------------- */
  function CustomersTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [q, setQ] = useState('');
    const [list, setList] = useState([]);
    const [searching, setSearching] = useState(false);
    const [selected, setSelected] = useState(null);
    const [wallets, setWallets] = useState([]);
    const [ledger, setLedger] = useState([]);
    const [purchases, setPurchases] = useState([]);
    const [msg, setMsg] = useState(null);
    const [form, setForm] = useState({ full_name: '', phone: '', email: '', address: '', date_of_birth: '', home_branch_id: '' });
    const [edit, setEdit] = useState({ full_name: '', phone: '', address: '', date_of_birth: '', reason: '' });
    const [editBusy, setEditBusy] = useState(false);
    const [emailChange, setEmailChange] = useState({ open: false, newEmail: '', reason: '', busy: false });

    async function loadBranches() {
      const { data } = await supabase.from('branches').select('id,code,name,status').order('name');
      setBranches(data || []);
    }
    useEffect(() => {
      loadBranches();
      if (ctx.has('customer.view') && !ctx.has('customer.search')) loadRecent();
    }, []);

    const branchLabel = (id) => {
      const b = branches.find((x) => x.id === id);
      return b ? (b.code + ' — ' + b.name) : '—';
    };

    async function loadRecent() {
      const { data, error } = await supabase.from('customers')
        .select('id,customer_number,full_name,phone,email,home_branch_id,registration_branch_id,status,date_of_birth,address,created_at')
        .order('created_at', { ascending: false }).limit(50);
      if (error) setMsg({ type: 'err', text: error.message });
      else setList((data || []).map((c) => ({ ...c, customer_id: c.id, home_branch_name: branchLabel(c.home_branch_id) })));
    }

    async function doSearch(e) {
      if (e) e.preventDefault();
      if (q.trim().length < 2) return;
      setSearching(true);
      setMsg(null);
      const { data, error } = await supabase.rpc('search_customers', { p_query: q.trim() });
      if (error) setMsg({ type: 'err', text: error.message });
      else setList(data || []);
      setSearching(false);
    }

    async function viewCustomer(c) {
      setMsg(null);
      const cid = c.customer_id;
      const { data: full, error } = await supabase.from('customers').select('*').eq('id', cid).maybeSingle();
      if (error) setMsg({ type: 'err', text: error.message });
      const merged = Object.assign({}, c, full || {}, { customer_id: cid });
      setSelected(merged);
      setEdit({
        full_name: merged.full_name || '',
        phone: merged.phone || '',
        address: merged.address || '',
        date_of_birth: merged.date_of_birth || '',
        reason: ''
      });
      setWallets([]); setLedger([]); setPurchases([]);
      if (ctx.has('wallet.view')) {
        const [w, l] = await Promise.all([
          supabase.from('branch_wallet_balances').select('customer_id,branch_id,balance').eq('customer_id', cid),
          supabase.from('reward_transactions').select('id,transaction_type,amount,reason,created_at,branch_id').eq('customer_id', cid).order('created_at', { ascending: false }).limit(30)
        ]);
        if (!w.error) setWallets(w.data || []);
        if (!l.error) setLedger(l.data || []);
      }
      if (ctx.has('purchase.view')) {
        const { data: p } = await supabase.from('purchases')
          .select('id,receipt_reference,gross_amount,reward_amount,actual_purchase_at,status,branch_id')
          .eq('customer_id', cid).order('actual_purchase_at', { ascending: false }).limit(20);
        setPurchases(p || []);
      }
    }


const EDGE_FUNCTIONS_BASE = "https://baaafhyjoytgkxiapizb.supabase.co/functions/v1";

async function triggerInitialPinSetup(customer) {
  const customerId = customer && (customer.id || customer.customer_id);
  if (!customer || !customer.email || !customerId) return;
  try {
    const { data: sessionData } = await supabase.auth.getSession();
    const accessToken = sessionData && sessionData.session && sessionData.session.access_token;
    if (!accessToken) return;
    const res = await fetch(`${EDGE_FUNCTIONS_BASE}/manage-customer-pin`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${accessToken}`,
      },
      body: JSON.stringify({
        action: "issue_initial_setup",
        customer_id: customerId,
        reason: "initial_registration",
      }),
    });
    if (!res.ok) {
      const body = await res.text().catch(() => "");
      console.warn("Initial PIN setup email rejected:", res.status, body);
    }
  } catch (err) {
    console.warn("Initial PIN setup failed (non-blocking):", err);
  }
}

async function resetCustomerPin(customerId, reason = "Staff-assisted reset") {
  const { data: sessionData } = await supabase.auth.getSession();
  const accessToken = sessionData && sessionData.session && sessionData.session.access_token;
  if (!accessToken) throw new Error("Missing active staff session.");
  const res = await fetch(`${EDGE_FUNCTIONS_BASE}/manage-customer-pin`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${accessToken}`,
    },
    body: JSON.stringify({
      action: "issue_staff_reset",
      customer_id: customerId,
      reason,
    }),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok || !data.ok) throw new Error(data.error || "Could not send PIN reset link.");
  return data;
}

async function triggerWelcomeEmail(customer) {
  const customerId = customer && (customer.id || customer.customer_id);
  if (!customer || !customer.email || !customerId) {
    console.warn("Welcome email skipped: missing email or customer id", customer);
    return;
  }
  try {
    const { data: sessionData } = await supabase.auth.getSession();
    const accessToken = sessionData && sessionData.session && sessionData.session.access_token;
    if (!accessToken) {
      console.warn("Welcome email skipped: no active staff session");
      return;
    }

    const res = await fetch(`${EDGE_FUNCTIONS_BASE}/send-loyalty-email`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${accessToken}`,
      },
      body: JSON.stringify({
        email_type: "customer_welcome",
        idempotency_key: `welcome-${customerId}`,
        recipient_email: customer.email,
        customer_id: customerId,
        template_data: {
          full_name: customer.full_name,
          customer_number: customer.customer_number,
          home_branch: customer.home_branch_name || "Iba, Village Bus Stop LASU-Iba Road",
        },
      }),
    });
    if (!res.ok) {
      const body = await res.text().catch(() => "");
      console.warn("Welcome email rejected:", res.status, body);
    }
  } catch (err) {
    console.warn("Welcome email enqueue failed (non-blocking):", err);
  }
}


async function triggerEmailChangeVerification({
  requestId,
  customer,
  newEmail,
  rawToken,
  expiresIn = "24 hours",
}) {
  const { data: sessionData } = await supabase.auth.getSession();
  const accessToken = sessionData && sessionData.session && sessionData.session.access_token;
  if (!accessToken) {
    throw new Error("Missing active staff session for email verification dispatch.");
  }

  const verifyUrl = new URL(`${EDGE_FUNCTIONS_BASE}/verify-email-change`);
  verifyUrl.searchParams.set("token", rawToken);

  const res = await fetch(`${EDGE_FUNCTIONS_BASE}/send-loyalty-email`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${accessToken}`,
    },
    body: JSON.stringify({
      email_type: "email_change_verification",
      idempotency_key: `email-change-${requestId}`,
      recipient_email: newEmail,
      customer_id: customer.id,
      email_change_request_id: requestId,
      template_data: {
        full_name: customer.full_name,
        verify_url: verifyUrl.toString(),
        expires_in: expiresIn,
      },
    }),
  });

  const payload = await res.json().catch(() => ({}));
  if (!res.ok || !payload.ok) {
    throw new Error(payload.error || "Failed to dispatch verification email.");
  }
  return payload;
}

async function requestCustomerEmailChangeFlow(customer, newEmail, reason = "") {
  const { data, error } = await supabase.rpc("request_customer_email_change", {
    p_customer_id: customer.id || customer.customer_id,
    p_new_email: newEmail.trim(),
    p_reason: reason.trim() || null,
  });
  if (error) throw error;

  const reqRow = Array.isArray(data) ? data[0] : data;
  if (!reqRow || !reqRow.request_id || !reqRow.raw_token) {
    throw new Error("Email change request did not return a verification token.");
  }

  await triggerEmailChangeVerification({
    requestId: reqRow.request_id,
    customer: { ...customer, id: reqRow.customer_id },
    newEmail: reqRow.new_email,
    rawToken: reqRow.raw_token,
  });

  return reqRow;
}

    async function register(e) {
      e.preventDefault();
      setMsg(null);
      const { data, error } = await supabase.rpc('register_customer', {
        p_full_name: form.full_name.trim(),
        p_phone: form.phone.trim(),
        p_email: form.email.trim(),
        p_address: form.address.trim(),
        p_date_of_birth: form.date_of_birth,
        p_home_branch_id: form.home_branch_id
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      const row = data && data[0];
      if (row) {
        void triggerWelcomeEmail({
          ...row,
          email: row.email || form.email.trim(),
          full_name: row.full_name || form.full_name.trim(),
          home_branch_name: branchLabel(row.home_branch_id || form.home_branch_id),
        });
        void triggerInitialPinSetup({
          ...row,
          email: row.email || form.email.trim(),
        });
      }
      setMsg({ type: 'ok', text: 'Registered ' + (row ? row.customer_number : '') + ' — ' + form.full_name });
      setForm({ full_name: '', phone: '', email: '', address: '', date_of_birth: '', home_branch_id: '' });
      if (ctx.has('customer.search') && q.trim().length >= 2) doSearch();
      else loadRecent();
    }

    async function saveProfile(e) {
      e.preventDefault();
      if (!selected) return;
      setEditBusy(true);
      setMsg(null);
      const { error } = await supabase.rpc('update_customer_profile', {
        p_customer_id: selected.customer_id,
        p_full_name: edit.full_name.trim(),
        p_phone: edit.phone.trim(),
        p_email: null,
        p_address: edit.address.trim(),
        p_date_of_birth: edit.date_of_birth || null,
        p_reason: edit.reason.trim()
      });
      setEditBusy(false);
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Customer profile updated. Change history recorded.' });
      viewCustomer({ customer_id: selected.customer_id });
    }

    const activeBranches = branches.filter((b) => b.status === 'active');
    const walletTotal = wallets.reduce((s, w) => s + Number(w.balance || 0), 0);

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="grid grid-2">
        ${ctx.has('customer.register') && html`<div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Register customer</h3><p className="card-sub">Staff registration only. Customer PIN is set privately by the customer after claiming their account.</p></div></div>
          <form onSubmit=${register} className="stack">
            <div className="field"><label className="label">Full name</label><input className="input" value=${form.full_name} onChange=${(e) => setForm({ ...form, full_name: e.target.value })} required=${true} /></div>
            <div className="form-grid">
              <div className="field"><label className="label">Phone</label><input className="input" placeholder="080…" value=${form.phone} onChange=${(e) => setForm({ ...form, phone: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Email</label><input className="input" type="email" value=${form.email} onChange=${(e) => setForm({ ...form, email: e.target.value })} required=${true} /></div>
            </div>
            <div className="field"><label className="label">Residential address</label><input className="input" value=${form.address} onChange=${(e) => setForm({ ...form, address: e.target.value })} required=${true} /></div>
            <div className="form-grid">
              <div className="field"><label className="label">Date of birth</label><input className="input" type="date" value=${form.date_of_birth} onChange=${(e) => setForm({ ...form, date_of_birth: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Home branch</label>
                <select className="select" value=${form.home_branch_id} onChange=${(e) => setForm({ ...form, home_branch_id: e.target.value })} required=${true}>
                  <option value="">Select branch…</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
            </div>
            <div className="form-actions"><button className="btn btn-primary">Register customer</button></div>
          </form>
        </div>`}

        <div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Find customers</h3><p className="card-sub">${ctx.has('customer.search') ? 'Search by name, phone, email or customer number.' : 'Showing most recent customers visible to your scope.'}</p></div></div>
          ${ctx.has('customer.search') ? html`<form onSubmit=${doSearch} className="row gap-8">
            <input className="input" placeholder="Search customers…" value=${q} onChange=${(e) => setQ(e.target.value)} />
            <button className="btn btn-secondary" disabled=${searching}>${searching ? 'Searching…' : 'Search'}</button>
          </form>` : html`<button className="btn btn-secondary btn-sm" onClick=${loadRecent}>Refresh list</button>`}
          <div className="stack mt-12">
            ${list.map((c) => html`<button key=${c.customer_id} className="picker-item" onClick=${() => viewCustomer(c)}>
              <span><span className="mono">${c.customer_number}</span> · ${c.full_name}</span>
              <span className="picker-meta">${c.phone} · ${c.home_branch_name || branchLabel(c.home_branch_id)}</span>
            </button>`)}
            ${list.length === 0 && html`<div className="empty">No customers found.</div>`}
          </div>
        </div>
      </div>

      ${selected && html`<div className="card card-pad mt-16">
        <div className="card-title-row">
          <div>
            <h3 className="card-title">${selected.full_name} <span className="mono muted">· ${selected.customer_number}</span></h3>
            <p className="card-sub">${selected.phone} · ${selected.email} · Home branch: ${branchLabel(selected.home_branch_id)} · Status: ${selected.status}</p>
            <div className="mt-8" style=${{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
              <button type="button" className="btn btn-sm" onClick=${() => setEmailChange((s) => ({ ...s, open: !s.open, newEmail: '', reason: '' }))}>${emailChange.open ? 'Cancel email change' : 'Request Email Change'}</button>
              <button type="button" className="btn btn-sm btn-ghost" onClick=${async () => {
                const reason = window.prompt('Reason for PIN reset (optional):', 'Staff-assisted reset');
                if (reason === null) return;
                setMsg(null);
                try {
                  await resetCustomerPin(selected.customer_id, reason.trim() || 'Staff-assisted reset');
                  setMsg({ type: 'ok', text: 'PIN reset link queued for ' + (selected.email || selected.customer_number) + '.' });
                } catch (err) {
                  setMsg({ type: 'err', text: err.message || 'PIN reset failed.' });
                }
              }}>Reset Customer PIN</button>
            </div>
            ${emailChange.open && html`
              <form className="card mt-12" onSubmit=${async (e) => {
                e.preventDefault();
                setEmailChange((s) => ({ ...s, busy: true }));
                setMsg(null);
                try {
                  const reqRow = await requestCustomerEmailChangeFlow(selected, emailChange.newEmail, emailChange.reason);
                  setEmailChange({ open: false, newEmail: '', reason: '', busy: false });
                  setMsg({ type: 'ok', text: 'Verification email queued for ' + reqRow.new_email + '. Current email stays active until verified.' });
                } catch (err) {
                  setEmailChange((s) => ({ ...s, busy: false }));
                  setMsg({ type: 'err', text: err.message || 'Email change request failed.' });
                }
              }}>
                <div className="field"><label className="label">New Email</label><input className="input" type="email" required=${true} value=${emailChange.newEmail} onInput=${(e) => setEmailChange((s) => ({ ...s, newEmail: e.target.value }))} /></div>
                <div className="field"><label className="label">Reason (optional)</label><input className="input" value=${emailChange.reason} onInput=${(e) => setEmailChange((s) => ({ ...s, reason: e.target.value }))} /></div>
                <button type="submit" className="btn btn-primary" disabled=${emailChange.busy}>${emailChange.busy ? 'Sending...' : 'Send Verification Email'}</button>
              </form>
            `}
          </div>
          <button className="btn btn-ghost btn-sm" onClick=${() => setSelected(null)}>Close</button>
        </div>

        ${ctx.has('wallet.view') && html`<div>
          <div className="row-between mb-8"><span className="section-title">Branch wallets</span><span className="small muted">Combined: <${Money} value=${walletTotal} /></span></div>
          <div className="wallet-grid">
            ${wallets.map((w) => html`<div key=${w.branch_id} className="wallet-card">
              <div className="wallet-branch">${branchLabel(w.branch_id)}</div>
              <div className="wallet-amount"><${Money} value=${w.balance} /></div>
            </div>`)}
            ${wallets.length === 0 && html`<div className="empty">No wallet activity yet.</div>`}
          </div>
        </div>`}

        ${ctx.has('purchase.view') && html`<div className="mt-16">
          <div className="section-title">Recent purchases</div>
          <div className="table-wrap">
            <table className="tbl">
              <thead><tr><th>Receipt</th><th>Branch</th><th className="num">Gross</th><th className="num">Reward</th><th>Status</th><th>Purchased</th></tr></thead>
              <tbody>
                ${purchases.map((p) => html`<tr key=${p.id}>
                  <td className="mono">${p.receipt_reference}</td>
                  <td>${branchLabel(p.branch_id)}</td>
                  <td className="num"><${Money} value=${p.gross_amount} /></td>
                  <td className="num"><${Money} value=${p.reward_amount} /></td>
                  <td><span className=${'badge ' + (p.status === 'active' ? 'badge-green' : 'badge-gray')}>${p.status}</span></td>
                  <td>${fmtDate(p.actual_purchase_at)}</td>
                </tr>`)}
                ${purchases.length === 0 && html`<tr><td colSpan="6" className="muted">No purchases recorded.</td></tr>`}
              </tbody>
            </table>
          </div>
        </div>`}

        ${ctx.has('wallet.view') && html`<div className="mt-16">
          <div className="section-title">Recent ledger activity</div>
          <div className="table-wrap">
            <table className="tbl">
              <thead><tr><th>Type</th><th className="num">Amount</th><th>Branch</th><th>Reason</th><th>When</th></tr></thead>
              <tbody>
                ${ledger.map((l) => html`<tr key=${l.id}>
                  <td className="mono">${l.transaction_type}</td>
                  <td className="num"><${Money} value=${l.amount} signed=${true} /></td>
                  <td>${branchLabel(l.branch_id)}</td>
                  <td>${l.reason}</td>
                  <td>${fmtDate(l.created_at)}</td>
                </tr>`)}
                ${ledger.length === 0 && html`<tr><td colSpan="5" className="muted">No ledger entries.</td></tr>`}
              </tbody>
            </table>
          </div>
        </div>`}

        ${ctx.has('customer.update_profile') && html`<div className="mt-16">
          <div className="section-title">Update profile (registration branch only)</div>
          <form onSubmit=${saveProfile} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Full name</label><input className="input" value=${edit.full_name} onChange=${(e) => setEdit({ ...edit, full_name: e.target.value })} /></div>
              <div className="field"><label className="label">Phone</label><input className="input" value=${edit.phone} onChange=${(e) => setEdit({ ...edit, phone: e.target.value })} /></div>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">Address</label><input className="input" value=${edit.address} onChange=${(e) => setEdit({ ...edit, address: e.target.value })} /></div>
              <div className="field"><label className="label">Date of birth</label><input className="input" type="date" value=${edit.date_of_birth} onChange=${(e) => setEdit({ ...edit, date_of_birth: e.target.value })} /></div>
            </div>
            <div className="field"><label className="label">Reason for change (mandatory)</label><input className="input" value=${edit.reason} onChange=${(e) => setEdit({ ...edit, reason: e.target.value })} required=${true} /></div>
            <div className="form-actions"><button className="btn btn-primary" disabled=${editBusy}>${editBusy ? 'Saving…' : 'Save profile changes'}</button></div>
          </form>
        </div>`}
      </div>`}
    </div>`;
  }

  /* ---------------- Purchases ---------------- */
  function PurchasesTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [picked, setPicked] = useState(null);
    const [form, setForm] = useState({ branch_id: '', receipt_reference: '', actual_purchase_at: toLocalInput(new Date()), gross_amount: '', rewards_redeemed_amount: '0' });
    const [reason, setReason] = useState('');
    const [authId, setAuthId] = useState('');
    const [pending, setPending] = useState([]);
    const [history, setHistory] = useState([]);
    const [msg, setMsg] = useState(null);

    async function loadBranches() {
      const { data } = await supabase.from('branches').select('id,code,name,status').order('name');
      setBranches(data || []);
    }
    async function loadPending() {
      if (!ctx.has('purchase.approve_cross_branch')) return;
      const { data } = await supabase.from('purchase_authorisations')
        .select('*, customers(full_name, customer_number)')
        .eq('status', 'pending').order('requested_at', { ascending: false });
      setPending(data || []);
    }
    async function loadHistory() {
      if (!ctx.has('purchase.view')) return;
      const { data, error } = await supabase.from('purchases')
        .select('id,receipt_reference,gross_amount,rewards_redeemed_amount,reward_amount,actual_purchase_at,status,branch_id,customer_id,authorisation_id, customers(full_name,customer_number), branches(name,code)')
        .order('actual_purchase_at', { ascending: false }).limit(50);
      if (!error) setHistory(data || []);
    }
    useEffect(() => { loadBranches(); loadPending(); loadHistory(); }, []);

    const branchLabel = (id) => {
      const b = branches.find((x) => x.id === id);
      return b ? b.code + ' — ' + b.name : '—';
    };
    const activeBranches = branches.filter((b) => b.status === 'active');
    const crossBranch = picked && form.branch_id && picked.home_branch_id !== form.branch_id;

    async function submitPurchase(e) {
      e.preventDefault();
      setMsg(null);
      if (!picked) return setMsg({ type: 'err', text: 'Pick a customer first.' });
      const ts = form.actual_purchase_at ? new Date(form.actual_purchase_at).toISOString() : new Date().toISOString();
      const { data, error } = await supabase.rpc('record_purchase', {
        p_customer_id: picked.customer_id,
        p_branch_id: form.branch_id,
        p_receipt_reference: form.receipt_reference.trim(),
        p_actual_purchase_at: ts,
        p_gross_amount: Number(form.gross_amount),
        p_rewards_redeemed_amount: Number(form.rewards_redeemed_amount || 0),
        p_authorisation_id: authId.trim() || null
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      const row = data && data[0];
      setMsg({ type: 'ok', text: 'Purchase recorded. Reward earned: ₦' + fmtNum(row ? row.reward_amount : 0) });
      setForm({ ...form, receipt_reference: '', gross_amount: '', rewards_redeemed_amount: '0' });
      setAuthId('');
      loadHistory();
    }

    async function requestCrossBranch() {
      setMsg(null);
      if (!picked || !form.branch_id) return setMsg({ type: 'err', text: 'Pick customer and branch first.' });
      const ts = form.actual_purchase_at ? new Date(form.actual_purchase_at).toISOString() : new Date().toISOString();
      const { data, error } = await supabase.rpc('request_cross_branch_purchase', {
        p_customer_id: picked.customer_id,
        p_purchasing_branch_id: form.branch_id,
        p_receipt_reference: form.receipt_reference.trim(),
        p_actual_purchase_at: ts,
        p_gross_amount: Number(form.gross_amount),
        p_rewards_redeemed_amount: Number(form.rewards_redeemed_amount || 0),
        p_reason: reason.trim()
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setAuthId(data);
      setMsg({ type: 'ok', text: 'Cross-branch authorisation requested. ID: ' + data });
      loadPending();
    }

    async function decide(id, decision) {
      setMsg(null);
      const { error } = await supabase.rpc('decide_cross_branch_purchase', { p_authorisation_id: id, p_decision: decision, p_notes: '' });
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Authorisation ' + decision + '.' });
      loadPending();
    }

    return html`<div>
      <${Notice} msg=${msg} />
      ${ctx.has('purchase.record') && html`<div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Record purchase</h3><p className="card-sub">Receipts must be submitted within 72 hours of the actual purchase time. Rewards are earned on the eligible amount (gross minus redemption).</p></div></div>
        <div className="stack">
          <${CustomerPicker} picked=${picked} onPick=${setPicked} />
          <form onSubmit=${submitPurchase} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Purchasing branch</label>
                <select className="select" value=${form.branch_id} onChange=${(e) => setForm({ ...form, branch_id: e.target.value })} required=${true}>
                  <option value="">Select branch…</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
              <div className="field"><label className="label">Receipt reference</label><input className="input" value=${form.receipt_reference} onChange=${(e) => setForm({ ...form, receipt_reference: e.target.value })} required=${true} /></div>
            </div>
            <div className="form-grid-3">
              <div className="field"><label className="label">Actual purchase time</label><input className="input" type="datetime-local" value=${form.actual_purchase_at} onChange=${(e) => setForm({ ...form, actual_purchase_at: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Gross amount (₦)</label><input className="input" type="number" step="0.01" value=${form.gross_amount} onChange=${(e) => setForm({ ...form, gross_amount: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Rewards redeemed (₦)</label><input className="input" type="number" step="0.01" value=${form.rewards_redeemed_amount} onChange=${(e) => setForm({ ...form, rewards_redeemed_amount: e.target.value })} /></div>
            </div>

            ${crossBranch && html`<div className="alert alert-warn">
              <b>Cross-branch purchase.</b> Customer home branch differs from the purchasing branch. Management or Superadmin approval is required before recording.
              ${ctx.has('purchase.request_cross_branch') && html`<div className="row gap-8 mt-8">
                <input className="input" placeholder="Reason for cross-branch purchase" value=${reason} onChange=${(e) => setReason(e.target.value)} />
                <button type="button" className="btn btn-secondary" onClick=${requestCrossBranch}>Request approval</button>
              </div>`}
              <div className="field mt-8"><label className="label">Approved authorisation ID</label><input className="input mono" value=${authId} onChange=${(e) => setAuthId(e.target.value)} placeholder="Paste approved authorisation ID" /></div>
            </div>`}

            <div className="form-actions"><button className="btn btn-primary">Record purchase</button></div>
          </form>
        </div>
      </div>`}

      ${ctx.has('purchase.approve_cross_branch') && html`<div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Pending cross-branch approvals</h3><p className="card-sub">Only Management and Superadmin can approve. Branch Managers cannot.</p></div></div>
        <div className="stack">
          ${pending.map((a) => html`<div key=${a.id} className="list-row">
            <div>
              <div><b>${a.customers ? a.customers.full_name : 'Customer'}</b> · Receipt <span className="mono">${a.receipt_reference}</span> · Gross <${Money} value=${a.gross_amount} /></div>
              <div className="approval-meta">ID: <span className="mono">${a.id}</span> · Reason: ${a.requested_reason || '—'} · Requested ${fmtDate(a.requested_at)}</div>
            </div>
            <div className="row gap-8">
              <button className="btn btn-primary btn-sm" onClick=${() => decide(a.id, 'approved')}>Approve</button>
              <button className="btn btn-danger btn-sm" onClick=${() => decide(a.id, 'rejected')}>Reject</button>
            </div>
          </div>`)}
          ${pending.length === 0 && html`<div className="empty">No pending authorisations.</div>`}
        </div>
      </div>`}

      ${ctx.has('purchase.view') && html`<div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Purchase history</h3><p className="card-sub">Most recent 50 purchases visible to your scope.</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>Receipt</th><th>Customer</th><th>Branch</th><th className="num">Gross</th><th className="num">Redeemed</th><th className="num">Reward</th><th>Status</th><th>Purchased</th></tr></thead>
            <tbody>
              ${history.map((p) => html`<tr key=${p.id}>
                <td className="mono">${p.receipt_reference}</td>
                <td>${p.customers ? p.customers.full_name : '—'}<div className="small muted mono">${p.customers ? p.customers.customer_number : ''}</div></td>
                <td>${p.branches ? p.branches.code + ' — ' + p.branches.name : branchLabel(p.branch_id)}</td>
                <td className="num"><${Money} value=${p.gross_amount} /></td>
                <td className="num"><${Money} value=${p.rewards_redeemed_amount} /></td>
                <td className="num"><${Money} value=${p.reward_amount} /></td>
                <td><span className=${'badge ' + (p.status === 'active' ? 'badge-green' : 'badge-gray')}>${p.status}</span></td>
                <td>${fmtDate(p.actual_purchase_at)}</td>
              </tr>`)}
              ${history.length === 0 && html`<tr><td colSpan="8" className="muted">No purchases recorded yet.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>`}
    </div>`;
  }

  /* ---------------- Redemptions ---------------- */
  function RedemptionsTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [picked, setPicked] = useState(null);
    const [form, setForm] = useState({ branch_id: '', receipt_reference: '', purchase_cost: '', redemption_amount: '', actual_purchase_at: toLocalInput(new Date()) });
    const [history, setHistory] = useState([]);
    const [msg, setMsg] = useState(null);

    async function loadBranches() {
      const { data } = await supabase.from('branches').select('id,code,name,status').order('name');
      setBranches(data || []);
    }
    async function loadHistory() {
      if (!ctx.has('redemption.view')) return;
      const { data, error } = await supabase.from('redemptions')
        .select('*, customers(full_name,customer_number), branches(name,code), purchases(receipt_reference)')
        .order('processed_at', { ascending: false }).limit(50);
      if (error) setMsg({ type: 'err', text: error.message });
      else setHistory(data || []);
    }
    useEffect(() => { loadBranches(); loadHistory(); }, []);

    const activeBranches = branches.filter((b) => b.status === 'active');

    async function submit(e) {
      e.preventDefault();
      setMsg(null);
      if (!picked) return setMsg({ type: 'err', text: 'Pick a customer first.' });
      const ts = form.actual_purchase_at ? new Date(form.actual_purchase_at).toISOString() : new Date().toISOString();
      const { data, error } = await supabase.rpc('record_purchase', {
        p_customer_id: picked.customer_id,
        p_branch_id: form.branch_id,
        p_receipt_reference: form.receipt_reference.trim(),
        p_actual_purchase_at: ts,
        p_gross_amount: Number(form.purchase_cost),
        p_rewards_redeemed_amount: Number(form.redemption_amount),
        p_authorisation_id: null
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      const row = data && data[0];
      setMsg({ type: 'ok', text: 'Redemption processed inside the sale. Reward earned on remaining amount: ₦' + fmtNum(row ? row.reward_amount : 0) });
      setForm({ ...form, receipt_reference: '', purchase_cost: '', redemption_amount: '' });
      loadHistory();
    }

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="alert alert-warn mb-12">
        <b>Cross-branch redemption is disabled.</b> Rewards can only be redeemed at the branch where they were earned. Redemption is recorded atomically as part of the sale; the reward is earned on the amount not paid with rewards.
      </div>

      ${ctx.has('redemption.process') && html`<div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Process redemption at point of sale</h3><p className="card-sub">This records the sale with the redeemed amount. The customer receives a reward only on the remaining eligible amount.</p></div></div>
        <div className="stack">
          <${CustomerPicker} picked=${picked} onPick=${setPicked} />
          <form onSubmit=${submit} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Branch</label>
                <select className="select" value=${form.branch_id} onChange=${(e) => setForm({ ...form, branch_id: e.target.value })} required=${true}>
                  <option value="">Select branch…</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
              <div className="field"><label className="label">Receipt / sale reference</label><input className="input" value=${form.receipt_reference} onChange=${(e) => setForm({ ...form, receipt_reference: e.target.value })} required=${true} /></div>
            </div>
            <div className="form-grid-3">
              <div className="field"><label className="label">Purchase cost (₦)</label><input className="input" type="number" step="0.01" value=${form.purchase_cost} onChange=${(e) => setForm({ ...form, purchase_cost: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Redemption amount (₦)</label><input className="input" type="number" step="0.01" value=${form.redemption_amount} onChange=${(e) => setForm({ ...form, redemption_amount: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Sale time</label><input className="input" type="datetime-local" value=${form.actual_purchase_at} onChange=${(e) => setForm({ ...form, actual_purchase_at: e.target.value })} required=${true} /></div>
            </div>
            <div className="form-actions"><button className="btn btn-primary">Process redemption</button></div>
          </form>
        </div>
      </div>`}

      ${ctx.has('redemption.view') && html`<div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Redemption history</h3><p className="card-sub">Linked to physical purchases and ledger debits.</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>When</th><th>Customer</th><th>Branch</th><th className="num">Redeemed</th><th className="num">Purchase cost</th><th>Reference</th><th>Status</th></tr></thead>
            <tbody>
              ${history.map((r) => html`<tr key=${r.id}>
                <td>${fmtDate(r.processed_at)}</td>
                <td>${r.customers ? r.customers.full_name : '—'}<div className="small muted mono">${r.customers ? r.customers.customer_number : ''}</div></td>
                <td>${r.branches ? r.branches.code + ' — ' + r.branches.name : '—'}</td>
                <td className="num"><${Money} value=${r.amount} /></td>
                <td className="num"><${Money} value=${r.purchase_cost} /></td>
                <td className="mono">${r.purchase_reference}</td>
                <td><span className=${'badge ' + (r.status === 'completed' ? 'badge-green' : 'badge-gray')}>${r.status}</span></td>
              </tr>`)}
              ${history.length === 0 && html`<tr><td colSpan="7" className="muted">No redemptions yet.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>`}
    </div>`;
  }

  /* ---------------- Refunds ---------------- */
  function RefundsTab({ ctx }) {
    const [receipt, setReceipt] = useState('');
    const [matches, setMatches] = useState([]);
    const [purchase, setPurchase] = useState(null);
    const [returned, setReturned] = useState('');
    const [verification, setVerification] = useState('');
    const [notes, setNotes] = useState('');
    const [history, setHistory] = useState([]);
    const [msg, setMsg] = useState(null);

    async function loadHistory() {
      if (!ctx.has('refund.view')) return;
      const { data, error } = await supabase.from('purchase_refunds')
        .select('*, customers(full_name,customer_number), branches(name,code), purchases(receipt_reference)')
        .order('processed_at', { ascending: false }).limit(50);
      if (!error) setHistory(data || []);
    }
    useEffect(() => { loadHistory(); }, []);

    async function findPurchase(e) {
      e.preventDefault();
      setMsg(null); setMatches([]); setPurchase(null);
      const { data, error } = await supabase.from('purchases')
        .select('*, customers(full_name,customer_number), branches(name,code)')
        .eq('receipt_reference', receipt.trim())
        .order('actual_purchase_at', { ascending: false }).limit(5);
      if (error) return setMsg({ type: 'err', text: error.message });
      if (!data || data.length === 0) return setMsg({ type: 'err', text: 'Purchase not found for that receipt.' });
      if (data.length === 1) setPurchase(data[0]);
      else setMatches(data);
    }

    async function submitRefund(e) {
      e.preventDefault();
      setMsg(null);
      if (!purchase) return setMsg({ type: 'err', text: 'Find and select an original purchase first.' });
      const { data, error } = await supabase.rpc('process_purchase_refund', {
        p_purchase_id: purchase.id,
        p_returned_value: Number(returned),
        p_receipt_verification_notes: verification.trim(),
        p_notes: notes.trim() || null
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Refund processed. Refund ID: ' + data });
      setReturned(''); setNotes(''); setVerification('');
      loadHistory();
    }

    const preview = purchase && returned ? round2(Number(returned) * Number(purchase.reward_rate_percent) / 100) : null;

    function round2(n) { return Math.round((Number(n) + Number.EPSILON) * 100) / 100; }

    return html`<div>
      <${Notice} msg=${msg} />
      ${ctx.has('refund.process') && html`<div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Process purchase refund</h3><p className="card-sub">Uses the original purchase reward rate, never the current branch rate. Deducts only available balance and writes off any shortfall.</p></div></div>
        <form onSubmit=${findPurchase} className="row gap-8 mb-12">
          <input className="input" placeholder="Original receipt reference" value=${receipt} onChange=${(e) => setReceipt(e.target.value)} required=${true} />
          <button className="btn btn-secondary">Find purchase</button>
        </form>
        ${matches.length > 1 && html`<div className="stack mb-12">
          <span className="section-title">Multiple purchases match — select one</span>
          ${matches.map((p) => html`<button key=${p.id} className="picker-item" onClick=${() => { setPurchase(p); setMatches([]); }}>
            <span><span className="mono">${p.receipt_reference}</span> · ${p.branches ? p.branches.name : ''} · ${fmtDate(p.actual_purchase_at)}</span>
            <span className="picker-meta">Gross <${Money} value=${p.gross_amount} /> · Rate ${p.reward_rate_percent}%</span>
          </button>`)}
        </div>`}
        ${purchase && html`<div className="stack">
          <div className="side-note">
            <b>${purchase.customers ? purchase.customers.full_name : 'Customer'}</b> · ${purchase.branches ? purchase.branches.code + ' — ' + purchase.branches.name : ''} · Receipt <span className="mono">${purchase.receipt_reference}</span><br/>
            Gross <${Money} value=${purchase.gross_amount} /> · Original rate <b>${purchase.reward_rate_percent}%</b> · Recorded ${fmtDate(purchase.actual_purchase_at)}
          </div>
          <form onSubmit=${submitRefund} className="stack">
            <div className="form-grid-3">
              <div className="field"><label className="label">Returned value (₦)</label><input className="input" type="number" step="0.01" value=${returned} onChange=${(e) => setReturned(e.target.value)} required=${true} /></div>
              <div className="field"><label className="label">Receipt verification notes (mandatory)</label><input className="input" value=${verification} onChange=${(e) => setVerification(e.target.value)} required=${true} /></div>
              <div className="field"><label className="label">Optional notes</label><input className="input" value=${notes} onChange=${(e) => setNotes(e.target.value)} /></div>
            </div>
            ${preview != null && html`<div className="side-note">Calculated reward reduction preview: <b><${Money} value=${preview} /></b> (original rate ${purchase.reward_rate_percent}%). Actual deduction is capped at available wallet balance; shortfall is written off.</div>`}
            <div className="form-actions"><button className="btn btn-primary">Process refund</button></div>
          </form>
        </div>`}
      </div>`}

      ${ctx.has('refund.view') && html`<div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Refund history</h3><p className="card-sub">Calculated reduction, actual deduction and written-off shortfall are recorded separately.</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>When</th><th>Customer</th><th>Branch</th><th>Receipt</th><th className="num">Returned</th><th className="num">Rate</th><th className="num">Calc</th><th className="num">Deducted</th><th className="num">Write-off</th><th>Status</th></tr></thead>
            <tbody>
              ${history.map((r) => html`<tr key=${r.id}>
                <td>${fmtDate(r.processed_at)}</td>
                <td>${r.customers ? r.customers.full_name : '—'}<div className="small muted mono">${r.customers ? r.customers.customer_number : ''}</div></td>
                <td>${r.branches ? r.branches.code : '—'}</td>
                <td className="mono">${r.purchases ? r.purchases.receipt_reference : '—'}</td>
                <td className="num"><${Money} value=${r.returned_value} /></td>
                <td className="num">${r.original_reward_rate_percent}%</td>
                <td className="num"><${Money} value=${r.calculated_reward_reduction} /></td>
                <td className="num"><${Money} value=${r.actual_deduction} /></td>
                <td className="num"><${Money} value=${r.written_off_shortfall} /></td>
                <td><span className=${'badge ' + (r.status === 'completed' ? 'badge-green' : 'badge-gray')}>${r.status}</span></td>
              </tr>`)}
              ${history.length === 0 && html`<tr><td colSpan="10" className="muted">No refunds yet.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>`}
    </div>`;
  }

  /* ---------------- Adjustments & Reversals ---------------- */
  function AdjustmentsTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [picked, setPicked] = useState(null);
    const [form, setForm] = useState({ branch_id: '', amount: '', direction: 'credit', reason: '', reference: '' });
    const [recent, setRecent] = useState([]);
    const [msg, setMsg] = useState(null);

    async function loadBranches() {
      const { data } = await supabase.from('branches').select('id,code,name,status').order('name');
      setBranches(data || []);
    }
    async function loadRecent() {
      if (!ctx.has('wallet.view')) return;
      const { data, error } = await supabase.from('reward_transactions')
        .select('id,customer_id,branch_id,transaction_type,amount,reason,created_at, customers(full_name,customer_number), branches(name,code)')
        .order('created_at', { ascending: false }).limit(60);
      if (!error) setRecent(data || []);
    }
    useEffect(() => { loadBranches(); loadRecent(); }, []);

    const activeBranches = branches.filter((b) => b.status === 'active');

    async function adjust(e) {
      e.preventDefault();
      setMsg(null);
      if (!picked) return setMsg({ type: 'err', text: 'Pick a customer first.' });
      const { data, error } = await supabase.rpc('adjust_reward', {
        p_customer_id: picked.customer_id,
        p_branch_id: form.branch_id,
        p_amount: Number(form.amount),
        p_direction: form.direction,
        p_reason: form.reason.trim(),
        p_supporting_reference: form.reference.trim() || null
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Adjustment recorded. Ledger transaction: ' + data });
      setForm({ ...form, amount: '', reason: '', reference: '' });
      loadRecent();
    }

    async function reverse(tx) {
      const reason = window.prompt('Reason for reversal:');
      if (!reason) return;
      const { data, error } = await supabase.rpc('reverse_transaction', { p_transaction_id: tx.id, p_reason: reason });
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Reversed. Reversal transaction ID: ' + data });
      loadRecent();
    }

    return html`<div>
      <${Notice} msg=${msg} />
      ${ctx.has('adjustment.create') && html`<div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Manual reward adjustment</h3></div></div>
        <div className="stack">
          <${CustomerPicker} picked=${picked} onPick=${setPicked} />
          <form onSubmit=${adjust} className="stack">
            <div className="form-grid">
              <div className="field"><label className="label">Branch wallet</label>
                <select className="select" value=${form.branch_id} onChange=${(e) => setForm({ ...form, branch_id: e.target.value })} required=${true}>
                  <option value="">Select branch…</option>
                  ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
                </select>
              </div>
              <div className="field"><label className="label">Direction</label>
                <select className="select" value=${form.direction} onChange=${(e) => setForm({ ...form, direction: e.target.value })}>
                  <option value="credit">Credit (+)</option>
                  <option value="debit">Debit (−)</option>
                </select>
              </div>
            </div>
            <div className="form-grid">
              <div className="field"><label className="label">Amount (₦)</label><input className="input" type="number" step="0.01" value=${form.amount} onChange=${(e) => setForm({ ...form, amount: e.target.value })} required=${true} /></div>
              <div className="field"><label className="label">Supporting reference (optional)</label><input className="input" value=${form.reference} onChange=${(e) => setForm({ ...form, reference: e.target.value })} /></div>
            </div>
            <div className="field"><label className="label">Reason (mandatory)</label><input className="input" value=${form.reason} onChange=${(e) => setForm({ ...form, reason: e.target.value })} required=${true} /></div>
            <div className="form-actions"><button className="btn btn-primary">Apply adjustment</button></div>
          </form>
        </div>
      </div>`}

      ${ctx.has('wallet.view') && html`<div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Recent ledger entries</h3><p className="card-sub">Completed transactions are never deleted or overwritten — corrections use compensating reversals.</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>ID</th><th>Type</th><th>Customer</th><th>Branch</th><th className="num">Amount</th><th>Reason</th><th>When</th><th></th></tr></thead>
            <tbody>
              ${recent.map((tx) => html`<tr key=${tx.id}>
                <td className="mono">${tx.id}</td>
                <td className="mono">${tx.transaction_type}</td>
                <td>${tx.customers ? tx.customers.full_name : '—'}<div className="small muted mono">${tx.customers ? tx.customers.customer_number : ''}</div></td>
                <td>${tx.branches ? tx.branches.code : '—'}</td>
                <td className="num"><${Money} value=${tx.amount} signed=${true} /></td>
                <td>${tx.reason || '—'}</td>
                <td>${fmtDate(tx.created_at)}</td>
                <td>${ctx.has('reversal.create') && tx.transaction_type !== 'reversal' && Number(tx.amount) !== 0 && html`<button className="btn btn-danger btn-sm" onClick=${() => reverse(tx)}>Reverse</button>`}</td>
              </tr>`)}
              ${recent.length === 0 && html`<tr><td colSpan="8" className="muted">No ledger entries visible.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>`}
    </div>`;
  }

  /* ---------------- Reward Settings ---------------- */
  function RewardSettingsTab({ ctx }) {
    const [rates, setRates] = useState([]);
    const [branches, setBranches] = useState([]);
    const [form, setForm] = useState({ branch_id: '', rate_percent: '2', reason: '' });
    const [msg, setMsg] = useState(null);

    async function load() {
      const [r, b] = await Promise.all([
        supabase.from('branch_reward_settings').select('*, branches(name,code)').order('effective_from', { ascending: false }),
        supabase.from('branches').select('id,code,name,status').order('name')
      ]);
      if (r.error) setMsg({ type: 'err', text: r.error.message });
      else setRates(r.data || []);
      if (!b.error) setBranches(b.data || []);
    }
    useEffect(() => { load(); }, []);

    const activeBranches = branches.filter((b) => b.status === 'active');

    async function setRate(e) {
      e.preventDefault();
      setMsg(null);
      const { error } = await supabase.rpc('set_branch_reward_rate', {
        p_branch_id: form.branch_id,
        p_rate_percent: Number(form.rate_percent),
        p_effective_from: new Date().toISOString(),
        p_reason: form.reason.trim()
      });
      if (error) return setMsg({ type: 'err', text: error.message });
      setForm({ branch_id: '', rate_percent: '2', reason: '' });
      setMsg({ type: 'ok', text: 'Rate saved. Historical purchases keep their original snapshot rate.' });
      load();
    }

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Configure branch reward rate</h3><p className="card-sub">Rates are effective-dated. Auto-closes the currently open rate at the new effective time; exclusion constraint prevents overlapping periods.</p></div></div>
        <form onSubmit=${setRate} className="stack">
          <div className="form-grid-3">
            <div className="field"><label className="label">Branch</label>
              <select className="select" value=${form.branch_id} onChange=${(e) => setForm({ ...form, branch_id: e.target.value })} required=${true}>
                <option value="">Select branch…</option>
                ${activeBranches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
              </select>
            </div>
            <div className="field"><label className="label">Rate %</label><input className="input" type="number" step="0.01" min="0" max="100" value=${form.rate_percent} onChange=${(e) => setForm({ ...form, rate_percent: e.target.value })} required=${true} /></div>
            <div className="field"><label className="label">Reason</label><input className="input" value=${form.reason} onChange=${(e) => setForm({ ...form, reason: e.target.value })} required=${true} /></div>
          </div>
          <div className="form-actions"><button className="btn btn-primary">Save rate</button></div>
        </form>
      </div>

      <div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Rate history</h3><p className="card-sub">Every rate change is preserved. Old purchases never recalculate.</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>Branch</th><th className="num">Rate</th><th>Effective from</th><th>Effective to</th><th>Reason</th><th>Created</th></tr></thead>
            <tbody>
              ${rates.map((r) => html`<tr key=${r.id}>
                <td>${r.branches ? r.branches.code + ' — ' + r.branches.name : '—'}</td>
                <td className="num">${r.rate_percent}%</td>
                <td>${fmtDate(r.effective_from)}</td>
                <td>${r.effective_to ? fmtDate(r.effective_to) : html`<span className="badge badge-green">Open</span>`}</td>
                <td>${r.reason || '—'}</td>
                <td>${fmtDate(r.created_at)}</td>
              </tr>`)}
              ${rates.length === 0 && html`<tr><td colSpan="6" className="muted">No reward rates configured yet.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Reports ---------------- */
  function ReportsTab({ ctx }) {
    const today = new Date();
    const fromDefault = new Date(today.getTime() - 30 * 86400000);
    const isoDate = (d) => d.toISOString().slice(0, 10);
    const [from, setFrom] = useState(isoDate(fromDefault));
    const [to, setTo] = useState(isoDate(today));
    const [rows, setRows] = useState([]);
    const [err, setErr] = useState('');
    const [busy, setBusy] = useState(false);

    async function load() {
      setBusy(true); setErr('');
      const p_from = new Date(from + 'T00:00:00').toISOString();
      const p_to = new Date(to + 'T23:59:59').toISOString();
      const { data, error } = await supabase.rpc('get_branch_performance', { p_from, p_to });
      if (error) setErr(error.message);
      else setRows(data || []);
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    const totals = useMemo(() => rows.reduce((acc, r) => ({
      customers: acc.customers + Number(r.customers_count || 0),
      purchases: acc.purchases + Number(r.purchases_count || 0),
      purchase_value: acc.purchase_value + Number(r.purchase_value || 0),
      rewards_issued: acc.rewards_issued + Number(r.rewards_issued || 0),
      rewards_redeemed: acc.rewards_redeemed + Number(r.rewards_redeemed || 0),
      refunds_total: acc.refunds_total + Number(r.refunds_total || 0),
      adjustments_net: acc.adjustments_net + Number(r.adjustments_net || 0),
      wallet_liability: acc.wallet_liability + Number(r.wallet_liability || 0)
    }), { customers: 0, purchases: 0, purchase_value: 0, rewards_issued: 0, rewards_redeemed: 0, refunds_total: 0, adjustments_net: 0, wallet_liability: 0 }), [rows]);

    function downloadCsv() {
      const headers = ['branch_code','branch_name','customers_count','purchases_count','purchase_value','rewards_issued','rewards_redeemed','refunds_total','adjustments_net','wallet_liability'];
      const lines = [headers.join(',')].concat(rows.map((r) => headers.map((h) => '"' + String(r[h] == null ? '' : r[h]).replace(/"/g, '""') + '"').join(',')));
      const blob = new Blob([lines.join('\n')], { type: 'text/csv;charset=utf-8;' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url; a.download = 'penafort-branch-performance.csv';
      document.body.appendChild(a); a.click(); a.remove();
      URL.revokeObjectURL(url);
    }

    return html`<div>
      <div className="card card-pad mb-12">
        <div className="card-title-row">
          <div><h3 className="card-title">Branch performance report</h3><p className="card-sub">Aggregated server-side from live records, branch-scoped to your permissions.</p></div>
          ${ctx.has('report.export') && html`<button className="btn btn-secondary btn-sm" onClick=${downloadCsv} disabled=${rows.length === 0}>Export CSV</button>`}
        </div>
        <div className="row gap-8">
          <div className="field"><label className="label">From</label><input className="input" type="date" value=${from} onChange=${(e) => setFrom(e.target.value)} /></div>
          <div className="field"><label className="label">To</label><input className="input" type="date" value=${to} onChange=${(e) => setTo(e.target.value)} /></div>
          <button className="btn btn-primary" onClick=${load} disabled=${busy}>${busy ? 'Loading…' : 'Refresh'}</button>
        </div>
      </div>
      ${err && html`<${Notice} msg=${{ type: 'err', text: err }} />`}

      <div className="grid grid-4 mb-12">
        <div className="stat"><div className="stat-top"><span className="stat-label">Purchase value</span></div><div className="stat-value"><${Money} value=${totals.purchase_value} /></div></div>
        <div className="stat"><div className="stat-top"><span className="stat-label">Rewards issued</span></div><div className="stat-value"><${Money} value=${totals.rewards_issued} /></div></div>
        <div className="stat"><div className="stat-top"><span className="stat-label">Rewards redeemed</span></div><div className="stat-value"><${Money} value=${totals.rewards_redeemed} /></div></div>
        <div className="stat"><div className="stat-top"><span className="stat-label">Wallet liability</span></div><div className="stat-value"><${Money} value=${totals.wallet_liability} /></div></div>
      </div>

      <div className="card">
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr>
              <th>Branch</th><th className="num">Customers</th><th className="num">Purchases</th>
              <th className="num">Purchase value</th><th className="num">Rewards issued</th><th className="num">Redeemed</th>
              <th className="num">Refunds</th><th className="num">Adjustments net</th><th className="num">Wallet liability</th>
            </tr></thead>
            <tbody>
              ${rows.map((r) => html`<tr key=${r.branch_id}>
                <td><b>${r.branch_code}</b> — ${r.branch_name}</td>
                <td className="num">${Number(r.customers_count || 0).toLocaleString()}</td>
                <td className="num">${Number(r.purchases_count || 0).toLocaleString()}</td>
                <td className="num"><${Money} value=${r.purchase_value} /></td>
                <td className="num"><${Money} value=${r.rewards_issued} /></td>
                <td className="num"><${Money} value=${r.rewards_redeemed} /></td>
                <td className="num"><${Money} value=${r.refunds_total} /></td>
                <td className="num"><${Money} value=${r.adjustments_net} signed=${true} /></td>
                <td className="num"><${Money} value=${r.wallet_liability} /></td>
              </tr>`)}
              ${rows.length === 0 && html`<tr><td colSpan="9" className="muted">No report data for this period.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Birthday & CRM ---------------- */
  function CrmTab({ ctx }) {
    const [branches, setBranches] = useState([]);
    const [customers, setCustomers] = useState([]);
    const [filters, setFilters] = useState({ branch_id: '', month: '', upcoming: '0', reg_from: '', reg_to: '', search: '' });
    const [msg, setMsg] = useState(null);
    const [busy, setBusy] = useState(false);

    async function load() {
      setBusy(true);
      const [b, c] = await Promise.all([
        supabase.from('branches').select('id,code,name').order('name'),
        supabase.from('customers').select('id,customer_number,full_name,phone,email,date_of_birth,home_branch_id,created_at').order('created_at', { ascending: false }).limit(1000)
      ]);
      if (b.error) setMsg({ type: 'err', text: b.error.message });
      else setBranches(b.data || []);
      if (c.error) setMsg({ type: 'err', text: c.error.message });
      else setCustomers(c.data || []);
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    const branchLabel = (id) => {
      const b = branches.find((x) => x.id === id);
      return b ? b.code + ' — ' + b.name : '—';
    };

    function daysToBirthday(dob) {
      if (!dob) return null;
      const parts = String(dob).split('-').map(Number);
      if (parts.length !== 3) return null;
      const now = new Date();
      const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
      let next = new Date(now.getFullYear(), parts[1] - 1, parts[2]);
      if (next < today) next = new Date(now.getFullYear() + 1, parts[1] - 1, parts[2]);
      return Math.round((next - today) / 86400000);
    }

    const filtered = useMemo(() => {
      return customers.filter((c) => {
        if (filters.branch_id && c.home_branch_id !== filters.branch_id) return false;
        if (filters.month && c.date_of_birth) {
          const m = Number(String(c.date_of_birth).split('-')[1]);
          if (m !== Number(filters.month)) return false;
        } else if (filters.month && !c.date_of_birth) return false;
        if (filters.upcoming && filters.upcoming !== '0') {
          const d = daysToBirthday(c.date_of_birth);
          if (d == null || d > Number(filters.upcoming)) return false;
        }
        if (filters.reg_from && new Date(c.created_at) < new Date(filters.reg_from + 'T00:00:00')) return false;
        if (filters.reg_to && new Date(c.created_at) > new Date(filters.reg_to + 'T23:59:59')) return false;
        if (filters.search) {
          const s = filters.search.toLowerCase();
          const hay = [c.customer_number, c.full_name, c.phone, c.email].join(' ').toLowerCase();
          if (!hay.includes(s)) return false;
        }
        return true;
      });
    }, [customers, filters, branches]);

    async function exportCsv() {
      setMsg(null);
      const fields = ['customer_number','full_name','phone','email','date_of_birth','home_branch','registration_date'];
      const lines = [fields.join(',')];
      filtered.forEach((c) => {
        lines.push([
          c.customer_number,
          c.full_name,
          c.phone,
          c.email,
          c.date_of_birth || '',
          branchLabel(c.home_branch_id),
          c.created_at ? new Date(c.created_at).toISOString().slice(0, 10) : ''
        ].map((v) => '"' + String(v == null ? '' : v).replace(/"/g, '""') + '"').join(','));
      });
      const summary = JSON.stringify({ ...filters, count: filtered.length });
      const { error } = await supabase.rpc('log_customer_export', { p_filter_summary: summary, p_row_count: filtered.length });
      if (error) return setMsg({ type: 'err', text: error.message });
      const blob = new Blob([lines.join('\n')], { type: 'text/csv;charset=utf-8;' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url; a.download = 'penafort-crm-customers.csv';
      document.body.appendChild(a); a.click(); a.remove();
      URL.revokeObjectURL(url);
      setMsg({ type: 'ok', text: 'Export logged and downloaded (' + filtered.length + ' rows). Residential address is excluded.' });
    }

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Customer filters</h3><p className="card-sub">Birthday and registration filters. Residential addresses are excluded from export by default.</p></div>
          ${ctx.has('crm.export') && html`<button className="btn btn-primary btn-sm" onClick=${exportCsv} disabled=${busy || filtered.length === 0}>Export CSV</button>`}
        </div>
        <div className="form-grid-3">
          <div className="field"><label className="label">Home branch</label>
            <select className="select" value=${filters.branch_id} onChange=${(e) => setFilters({ ...filters, branch_id: e.target.value })}>
              <option value="">All branches</option>
              ${branches.map((b) => html`<option key=${b.id} value=${b.id}>${b.code} — ${b.name}</option>`)}
            </select>
          </div>
          <div className="field"><label className="label">Birthday month</label>
            <select className="select" value=${filters.month} onChange=${(e) => setFilters({ ...filters, month: e.target.value })}>
              <option value="">Any</option>
              ${Array.from({ length: 12 }, (_, i) => html`<option key=${i + 1} value=${String(i + 1)}>${new Date(2000, i, 1).toLocaleString('en-NG', { month: 'long' })}</option>`)}
            </select>
          </div>
          <div className="field"><label className="label">Upcoming birthdays</label>
            <select className="select" value=${filters.upcoming} onChange=${(e) => setFilters({ ...filters, upcoming: e.target.value })}>
              <option value="0">Off</option>
              <option value="7">Next 7 days</option>
              <option value="30">Next 30 days</option>
              <option value="60">Next 60 days</option>
            </select>
          </div>
          <div className="field"><label className="label">Registration from</label><input className="input" type="date" value=${filters.reg_from} onChange=${(e) => setFilters({ ...filters, reg_from: e.target.value })} /></div>
          <div className="field"><label className="label">Registration to</label><input className="input" type="date" value=${filters.reg_to} onChange=${(e) => setFilters({ ...filters, reg_to: e.target.value })} /></div>
          <div className="field"><label className="label">Search</label><input className="input" placeholder="Name, phone, email, number" value=${filters.search} onChange=${(e) => setFilters({ ...filters, search: e.target.value })} /></div>
        </div>
      </div>

      <div className="card">
        <div className="card-pad"><div className="card-title-row"><div><h3 className="card-title">Customers</h3><p className="card-sub">${busy ? 'Loading…' : filtered.length + ' matching customer(s)'}</p></div></div></div>
        <div className="table-wrap">
          <table className="tbl">
            <thead><tr><th>Customer #</th><th>Full name</th><th>Phone</th><th>Email</th><th>Date of birth</th><th>Home branch</th><th>Registered</th></tr></thead>
            <tbody>
              ${filtered.map((c) => html`<tr key=${c.id}>
                <td className="mono">${c.customer_number}</td>
                <td>${c.full_name}</td>
                <td>${c.phone}</td>
                <td>${c.email}</td>
                <td>${c.date_of_birth || '—'}</td>
                <td>${branchLabel(c.home_branch_id)}</td>
                <td>${fmtDateOnly(c.created_at)}</td>
              </tr>`)}
              ${filtered.length === 0 && html`<tr><td colSpan="7" className="muted">No matching customers.</td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    </div>`;
  }

  /* ---------------- Audit Logs ---------------- */
  function AuditTab({ ctx }) {
    const [logs, setLogs] = useState([]);
    const [q, setQ] = useState('');
    const [err, setErr] = useState('');
    const [busy, setBusy] = useState(false);

    async function load() {
      setBusy(true); setErr('');
      const { data, error } = await supabase.from('audit_logs')
        .select('id,created_at,actor_user_id,actor_staff_id,actor_customer_id,action,entity_type,entity_id,branch_id,reason,before_data,after_data,metadata')
        .order('created_at', { ascending: false }).limit(150);
      if (error) setErr(error.message);
      else setLogs(data || []);
      setBusy(false);
    }
    useEffect(() => { load(); }, []);

    const filtered = useMemo(() => {
      if (!q.trim()) return logs;
      const s = q.toLowerCase();
      return logs.filter((l) => [l.action, l.entity_type, l.reason].join(' ').toLowerCase().includes(s));
    }, [logs, q]);

    const actor = (l) => {
      if (l.actor_staff_id) return 'staff:' + String(l.actor_staff_id).slice(0, 8);
      if (l.actor_customer_id) return 'cust:' + String(l.actor_customer_id).slice(0, 8);
      if (l.actor_user_id) return 'user:' + String(l.actor_user_id).slice(0, 8);
      return 'operator';
    };

    return html`<div>
      ${err && html`<${Notice} msg=${{ type: 'err', text: err }} />`}
      <div className="card card-pad mb-12">
        <div className="card-title-row"><div><h3 className="card-title">Audit log</h3><p className="card-sub">Append-only record of sensitive actions. Branch-scoped unless organisation-wide.</p></div>
          <button className="btn btn-secondary btn-sm" onClick=${load} disabled=${busy}>${busy ? 'Loading…' : 'Refresh'}</button>
        </div>
        <input className="input" placeholder="Filter by action, entity or reason" value=${q} onChange=${(e) => setQ(e.target.value)} />
      </div>
      <div className="table-wrap">
        <table className="tbl">
          <thead><tr><th>When</th><th>Action</th><th>Entity</th><th>Actor</th><th>Branch</th><th>Reason</th><th>Details</th></tr></thead>
          <tbody>
            ${filtered.map((l) => html`<tr key=${l.id}>
              <td>${fmtDate(l.created_at)}</td>
              <td className="mono">${l.action}</td>
              <td>${l.entity_type}<div className="small muted mono">${l.entity_id ? String(l.entity_id).slice(0, 8) : ''}</div></td>
              <td className="mono small">${actor(l)}</td>
              <td className="mono small">${l.branch_id ? String(l.branch_id).slice(0, 8) : '—'}</td>
              <td>${l.reason || '—'}</td>
              <td>
                <details className="details">
                  <summary>View</summary>
                  <pre className="pre mt-8">${JSON.stringify({ before: l.before_data, after: l.after_data, metadata: l.metadata }, null, 2)}</pre>
                </details>
              </td>
            </tr>`)}
            ${filtered.length === 0 && html`<tr><td colSpan="7" className="muted">No audit entries visible.</td></tr>`}
          </tbody>
        </table>
      </div>
    </div>`;
  }

  /* ---------------- Settings ---------------- */
  function SettingsTab({ ctx }) {
    const [org, setOrg] = useState(null);
    const [cns, setCns] = useState(null);
    const [form, setForm] = useState({ receipt_deadline_hours: '', active_customer_definition: '', active_customer_window_days: '' });
    const [msg, setMsg] = useState(null);
    const [busy, setBusy] = useState(false);

    async function load() {
      const [o, c] = await Promise.all([
        supabase.from('organisation_settings').select('*').eq('id', 1).maybeSingle(),
        supabase.from('customer_number_settings').select('*').eq('id', 1).maybeSingle()
      ]);
      if (o.error) setMsg({ type: 'err', text: o.error.message });
      else {
        setOrg(o.data);
        if (o.data) setForm({
          receipt_deadline_hours: String(o.data.receipt_deadline_hours || 72),
          active_customer_definition: o.data.active_customer_definition || '',
          active_customer_window_days: o.data.active_customer_window_days == null ? '' : String(o.data.active_customer_window_days)
        });
      }
      if (!c.error) setCns(c.data);
    }
    useEffect(() => { load(); }, []);

    async function save(e) {
      e.preventDefault();
      setMsg(null); setBusy(true);
      const days = form.active_customer_window_days === '' ? null : Number(form.active_customer_window_days);
      const { error } = await supabase.rpc('update_organisation_settings', {
        p_receipt_deadline_hours: Number(form.receipt_deadline_hours),
        p_active_customer_definition: form.active_customer_definition,
        p_active_customer_window_days: days
      });
      setBusy(false);
      if (error) return setMsg({ type: 'err', text: error.message });
      setMsg({ type: 'ok', text: 'Organisation settings updated and audited.' });
      load();
    }

    return html`<div>
      <${Notice} msg=${msg} />
      <div className="grid grid-2">
        <div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Organisation profile</h3><p className="card-sub">Programme-wide configuration.</p></div></div>
          ${org && html`<div className="stack">
            <div><div className="label">Organisation</div><div>${org.organisation_name}</div></div>
            <div className="form-grid">
              <div><div className="label">Currency</div><div>${org.currency_code}</div></div>
              <div><div className="label">Timezone</div><div>${org.business_timezone}</div></div>
            </div>
            <div className="form-grid">
              <div><div className="label">Receipt deadline</div><div>${org.receipt_deadline_hours} hours</div></div>
              <div><div className="label">Rewards expire</div><div>${org.rewards_expire ? "Yes" : "No"}</div></div>
            </div>
            <div><div className="label">Cross-branch redemption</div><div>
              <span className="badge badge-gray">${org.cross_branch_redemption_enabled ? 'Enabled' : 'Disabled'}</span>
              <div className="small muted mt-8">Cross-branch redemption is disabled by policy and its multi-wallet allocation path is not yet implemented. Keep this disabled.</div>
            </div></div>
          </div>`}
        </div>

        <div className="card card-pad">
          <div className="card-title-row"><div><h3 className="card-title">Customer numbering</h3><p className="card-sub">Derived from inspected existing records; never assumed.</p></div></div>
          ${cns && html`<div className="stack">
            <div className="form-grid">
              <div><div className="label">Prefix</div><div className="mono">${cns.prefix || '—'}</div></div>
              <div><div className="label">Suffix</div><div className="mono">${cns.suffix || '—'}</div></div>
            </div>
            <div className="form-grid">
              <div><div className="label">Numeric padding</div><div>${cns.numeric_padding}</div></div>
              <div><div className="label">Configured</div><div><span className=${'badge ' + (cns.configured ? 'badge-green' : 'badge-amber')}>${cns.configured ? 'Yes' : 'No'}</span></div></div>
            </div>
            <div><div className="label">Notes</div><div className="small muted">${cns.notes || '—'}</div></div>
          </div>`}
        </div>
      </div>

      <div className="card card-pad mt-16">
        <div className="card-title-row"><div><h3 className="card-title">Editable policy settings</h3><p className="card-sub">Changes are audited. Cross-branch redemption remains controlled separately and stays disabled.</p></div></div>
        <form onSubmit=${save} className="stack">
          <div className="form-grid-3">
            <div className="field"><label className="label">Receipt deadline (hours)</label><input className="input" type="number" min="1" max="720" value=${form.receipt_deadline_hours} onChange=${(e) => setForm({ ...form, receipt_deadline_hours: e.target.value })} required=${true} /></div>
            <div className="field"><label className="label">Active customer window (days)</label><input className="input" type="number" min="1" value=${form.active_customer_window_days} onChange=${(e) => setForm({ ...form, active_customer_window_days: e.target.value })} placeholder="e.g. 90" /></div>
            <div className="field"><label className="label">Active customer definition</label><input className="input" value=${form.active_customer_definition} onChange=${(e) => setForm({ ...form, active_customer_definition: e.target.value })} placeholder="e.g. Customer with at least one purchase in window" /></div>
          </div>
          <div className="form-actions"><button className="btn btn-primary" disabled=${busy}>${busy ? 'Saving…' : 'Save organisation settings'}</button></div>
        </form>
      </div>
    </div>`;
  }

  /* ---------------- Shell ---------------- */
  function Shell({ ctx, user, onSignOut }) {
    const [tab, setTab] = useState('overview');
    const [open, setOpen] = useState(false);
    const visible = NAV.filter((n) => n.show(ctx));

    useEffect(() => {
      if (!visible.some((n) => n.id === tab)) setTab(visible[0] ? visible[0].id : 'overview');
    }, [ctx]);

    const active = visible.find((n) => n.id === tab) || visible[0];
    const initials = (ctx.full_name || user.email || 'U').split(/\s+/).map((s) => s[0]).slice(0, 2).join('').toUpperCase();

    let content = null;
    if (active) {
      if (active.id === 'overview') content = html`<${OverviewTab} ctx=${ctx} />`;
      else if (active.id === 'branches') content = html`<${BranchesTab} ctx=${ctx} />`;
      else if (active.id === 'staff') content = html`<${StaffTab} ctx=${ctx} />`;
      else if (active.id === 'customers') content = html`<${CustomersTab} ctx=${ctx} />`;
      else if (active.id === 'purchases') content = html`<${PurchasesTab} ctx=${ctx} />`;
      else if (active.id === 'redemptions') content = html`<${RedemptionsTab} ctx=${ctx} />`;
      else if (active.id === 'refunds') content = html`<${RefundsTab} ctx=${ctx} />`;
      else if (active.id === 'adjustments') content = html`<${AdjustmentsTab} ctx=${ctx} />`;
      else if (active.id === 'reward-settings') content = html`<${RewardSettingsTab} ctx=${ctx} />`;
      else if (active.id === 'reports') content = html`<${ReportsTab} ctx=${ctx} />`;
      else if (active.id === 'crm') content = html`<${CrmTab} ctx=${ctx} />`;
      else if (active.id === 'audit') content = html`<${AuditTab} ctx=${ctx} />`;
      else if (active.id === 'settings') content = html`<${SettingsTab} ctx=${ctx} />`;
    }

    function pick(id) { setTab(id); setOpen(false); }

    return html`<div className="shell">
      ${open && html`<div className="overlay" onClick=${() => setOpen(false)}></div>`}
      <aside className=${'sidebar' + (open ? ' open' : '')}>
        <div className="sidebar-inner">
          <div className="brand">
            <img className="penafort-logo-img" src="/assets/Penafort%20logo%20green%20(1).png" alt="Penafort Energy logo" />
            <div>
              <div className="brand-name">Penafort Loyalty</div>
              <div className="brand-sub">Staff workspace</div>
            </div>
          </div>
          <nav className="nav">
            ${visible.map((n) => html`<button key=${n.id} className=${'nav-item' + (n.id === (active && active.id) ? ' active' : '')} onClick=${() => pick(n.id)}>
              <span className="nav-icon"><${Icon} name=${n.icon} size=${18} /></span>
              <span>${n.label}</span>
            </button>`)}
          </nav>
          <div className="sidebar-foot">${ctx.role ? ctx.role.name : 'Staff'}${ctx.branch ? ' · ' + ctx.branch.name : ''}</div>
        </div>
      </aside>

      <div className="main">
        <header className="topbar">
          <div className="topbar-left">
            <button className="hamburger btn btn-secondary btn-sm" onClick=${() => setOpen(true)} aria-label="Open menu"><${Icon} name="menu" size=${18} /></button>
            <div>
              <div className="topbar-title">${active ? active.label : 'Penafort Loyalty'}</div>
              <div className="topbar-sub">${ctx.full_name}${ctx.employee_id ? ' · ' + ctx.employee_id : ''}</div>
            </div>
          </div>
          <div className="topbar-right">
            <span className="live-chip"><span className="live-dot"></span>Live ledger</span>
            <div className="user-chip">
              <div className="avatar">${initials}</div>
              <div className="user-meta">
                <div className="user-name">${ctx.full_name}</div>
                <div className="user-role">${ctx.role ? ctx.role.name : ''}${ctx.branch ? ' · ' + ctx.branch.code : ''}</div>
              </div>
            </div>
            <button className="btn btn-ghost btn-sm" onClick=${onSignOut}>Sign out</button>
          </div>
        </header>
        <main className="content">${content}</main>
      </div>
    </div>`;
  }

  /* ---------------- App root ---------------- */
  function App() {
    const [user, setUser] = useState(null);
    const [booting, setBooting] = useState(true);
    const [ctx, setCtx] = useState(null);
    const [ctxLoading, setCtxLoading] = useState(false);
    const [blocked, setBlocked] = useState(null);

    useEffect(() => {
      supabase.auth.getSession().then(({ data: { session } }) => {
        setUser(session ? session.user : null);
        setBooting(false);
      });
      const sub = supabase.auth.onAuthStateChange((_e, session) => {
        setUser(session ? session.user : null);
      });
      return () => { sub.data.subscription.unsubscribe(); };
    }, []);

    useEffect(() => {
      if (!user) { setCtx(null); setBlocked(null); return; }
      let cancelled = false;
      async function loadCtx() {
        setCtxLoading(true);
        setBlocked(null);
        const { data: profile, error: pe } = await supabase.from('staff_profiles').select('*').eq('id', user.id).maybeSingle();
        if (cancelled) return;
        if (pe) { setBlocked({ title: 'Profile lookup failed', message: pe.message }); setCtxLoading(false); return; }
        if (!profile) { setBlocked({ title: 'Staff access only', message: 'This account has no staff profile. Customer accounts use the separate customer portal.' }); setCtxLoading(false); return; }
        if (profile.status !== 'active') { setBlocked({ title: 'Account ' + profile.status, message: 'Your staff account is not active. Contact an administrator.' }); setCtxLoading(false); return; }

        const { data: asg, error: ae } = await supabase.from('staff_role_assignments')
          .select('role_id,branch_id,roles(code,name,branch_scope)')
          .eq('staff_id', user.id).is('ended_at', null).maybeSingle();
        if (cancelled) return;
        if (ae) { setBlocked({ title: 'Role lookup failed', message: ae.message }); setCtxLoading(false); return; }
        if (!asg) { setBlocked({ title: 'No active role', message: 'Your account has no active role assignment.' }); setCtxLoading(false); return; }

        const { data: rp } = await supabase.from('role_permissions').select('permissions(code)').eq('role_id', asg.role_id);
        const codes = (rp || []).map((r) => r.permissions && r.permissions.code).filter(Boolean);
        let branch = null;
        if (asg.branch_id) {
          const { data: br } = await supabase.from('branches').select('id,code,name').eq('id', asg.branch_id).maybeSingle();
          branch = br || null;
        }
        const isOrgWide = !asg.branch_id || (asg.roles && asg.roles.branch_scope === 'org_wide');
        const perms = new Set(codes);
        if (cancelled) return;
        setCtx(Object.assign({}, profile, {
          role: asg.roles,
          branch,
          isOrgWide,
          perms,
          has: (c) => perms.has(c)
        }));
        setCtxLoading(false);
      }
      loadCtx();
      return () => { cancelled = true; };
    }, [user]);

    if (booting) return html`<${Boot} text="Starting Penafort Loyalty…" />`;
    if (!user) return html`<${LoginPage} onLogin=${setUser} />`;
    if (ctxLoading) return html`<${Boot} text="Loading your workspace…" />`;
    if (blocked) return html`<${Blocked} title=${blocked.title} message=${blocked.message} user=${user} onSignOut=${() => supabase.auth.signOut()} />`;
    if (ctx) return html`<${Shell} ctx=${ctx} user=${user} onSignOut=${() => supabase.auth.signOut()} />`;
    return null;
  }

  ReactDOM.createRoot(document.getElementById('root')).render(html`<${App} />`);
})();
