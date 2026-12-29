/**
 * MT5 Algo Manager & Price Alert Dashboard - Frontend Controller (Phase 2)
 */

const DashboardApp = (() => {
    let ws = null;
    let reconnectTimer = null;
    let terminals = [];
    let alerts = [];
    const livePrices = {};

    function init() {
        connectWebSocket();
        refreshAll();
        loadTelegram();
        bindHandlers();
        // Re-render every 5s so "last heartbeat" stays fresh and stale terminals flip
        setInterval(refreshAll, 5000);
    }

    function refreshAll() {
        fetchDashboardSummary();
        fetchTerminals();
        fetchPrices();
        fetchAlerts();
        fetchAlertHistory();
        loadLogs();
    }

    /* ---------- Price Alerts ---------- */
    function playAlertBeep() {
        try {
            const Ctx = window.AudioContext || window.webkitAudioContext;
            if (!Ctx) return;
            const ctx = new Ctx();
            const osc = ctx.createOscillator();
            const gain = ctx.createGain();
            osc.type = "sine";
            osc.frequency.value = 880;
            gain.gain.value = 0.12;
            osc.connect(gain);
            gain.connect(ctx.destination);
            osc.start();
            osc.stop(ctx.currentTime + 0.25);
        } catch (_) {}
    }

    async function fetchAlerts() {
        try {
            alerts = await api("/api/alerts");
            renderAlerts();
        } catch (err) { console.error("Alerts failed:", err); }
    }

    function renderAlerts() {
        const body = document.getElementById("alerts-table-body");
        if (!body) return;
        if (!alerts.length) {
            body.innerHTML = `<tr><td colspan="7" class="text-center py-4 text-secondary">
                <i class="bi bi-bell-slash fs-4 d-block mb-1"></i>
                No price alerts created yet. Add one on the left to monitor live MT5 ticks.</td></tr>`;
            return;
        }
        const statusBadge = {
            active: '<span class="badge text-bg-success">Active</span>',
            triggered: '<span class="badge text-bg-warning">Triggered</span>',
            disabled: '<span class="badge text-bg-secondary">Paused</span>',
        };
        const notifyLabel = { both: "Web + TG", website: "Web", telegram: "Telegram" };
        body.innerHTML = alerts.map((a) => {
            const cond = a.condition === "above"
                ? '<span class="badge text-bg-success-subtle text-success border border-success-subtle">Above &gt;=</span>'
                : '<span class="badge text-bg-danger-subtle text-danger border border-danger-subtle">Below &lt;=</span>';
            const live = a.live_price !== null && a.live_price !== undefined ? a.live_price : "—";
            const toggleIcon = a.status === "active" ? "bi-pause-fill" : "bi-arrow-repeat";
            const toggleTitle = a.status === "active" ? "Pause alert" : "Re-arm alert";
            return `<tr>
                <td class="fw-semibold">${esc(a.symbol)}</td>
                <td>${cond}</td>
                <td class="fw-semibold">${a.target_price}</td>
                <td class="text-info">${live}</td>
                <td class="small text-secondary">${notifyLabel[a.notify] || esc(a.notify)}</td>
                <td>${statusBadge[a.status] || esc(a.status)}</td>
                <td class="text-end text-nowrap">
                    <button class="btn btn-sm btn-outline-warning" data-alert-action="toggle" data-id="${a.id}" title="${toggleTitle}"><i class="bi ${toggleIcon}"></i></button>
                    <button class="btn btn-sm btn-outline-danger" data-alert-action="delete" data-id="${a.id}" title="Delete"><i class="bi bi-trash"></i></button>
                </td></tr>`;
        }).join("");
    }

    async function createAlert(e) {
        e.preventDefault();
        const symbol = document.getElementById("alert-symbol").value.trim().toUpperCase();
        const target_price = Number(document.getElementById("alert-price").value);
        const condition = document.getElementById("alert-condition").value;
        const notify = document.getElementById("alert-notify").value;
        try {
            await api("/api/alerts", {
                method: "POST",
                body: JSON.stringify({ symbol, condition, target_price, notify }),
            });
            document.getElementById("alert-price").value = "";
            await fetchAlerts();
            await fetchDashboardSummary();
            showToast("Alert added", `${symbol} ${condition === "above" ? ">=" : "<="} ${target_price}`, "success");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function onAlertAction(e) {
        const btn = e.target.closest("[data-alert-action]");
        if (!btn) return;
        const id = Number(btn.dataset.id);
        try {
            if (btn.dataset.alertAction === "toggle") {
                const updated = await api(`/api/alerts/${id}/toggle`, { method: "POST" });
                showToast("Alert updated", `${updated.symbol} is now ${updated.status}`, "info");
            } else if (btn.dataset.alertAction === "delete") {
                await api(`/api/alerts/${id}`, { method: "DELETE" });
                showToast("Alert deleted", "Removed from watchlist", "secondary");
            }
            await fetchAlerts();
            await fetchDashboardSummary();
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function fetchAlertHistory() {
        const body = document.getElementById("history-table-body");
        if (!body) return;
        try {
            const rows = await api("/api/alerts/history?limit=50");
            if (!rows.length) {
                body.innerHTML = '<tr><td colspan="5" class="text-center py-4 text-secondary">No triggered alerts recorded yet.</td></tr>';
                return;
            }
            body.innerHTML = rows.map((r) => {
                const cond = r.condition === "above" ? ">=" : "<=";
                const t = new Date(r.triggered_at).toLocaleString();
                return `<tr>
                    <td class="small text-nowrap">${esc(t)}</td>
                    <td class="fw-semibold">${esc(r.symbol)}</td>
                    <td>${cond} ${r.target_price}</td>
                    <td class="text-warning fw-semibold">${r.triggered_price}</td>
                    <td class="small text-secondary">${esc(r.notify)}</td></tr>`;
            }).join("");
        } catch (err) { console.error("Alert history failed:", err); }
    }

    async function clearAlertHistory() {
        if (!confirm("Clear triggered alert history?")) return;
        try {
            await api("/api/alerts/history", { method: "DELETE" });
            await fetchAlertHistory();
            await fetchDashboardSummary();
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    /* ---------- Event log ---------- */
    async function loadLogs() {
        const body = document.getElementById("log-table-body");
        if (!body) return;
        try {
            const level = document.getElementById("log-level").value;
            const rows = await api(`/api/logs?limit=100${level ? "&level=" + level : ""}`);
            if (!rows.length) {
                body.innerHTML = '<tr><td colspan="4" class="text-center py-3 text-secondary">No events yet.</td></tr>';
                return;
            }
            const badge = { error: "danger", warning: "warning", info: "secondary" };
            body.innerHTML = rows.map((r) => {
                const t = new Date(r.created_at.replace(" ", "T") + "Z");
                return `<tr>
                    <td class="small text-nowrap">${t.toLocaleString()}</td>
                    <td><span class="badge text-bg-${badge[r.level] || "secondary"}">${esc(r.level)}</span></td>
                    <td class="small">${esc(r.terminal_name || "-")}</td>
                    <td class="small">${esc(r.message)}</td></tr>`;
            }).join("");
        } catch (err) { console.error("Logs failed:", err); }
    }

    async function clearLogs() {
        if (!confirm("Delete the whole event log?")) return;
        try { await api("/api/logs", { method: "DELETE" }); await loadLogs(); }
        catch (err) { showToast("Error", err.message, "danger"); }
    }

    /* ---------- Telegram ---------- */
    const TG_PREFS = { notify_price: "tg-notify-price", notify_disconnect: "tg-notify-disconnect", notify_algo: "tg-notify-algo" };

    async function loadTelegram() {
        try {
            const s = await api("/api/telegram");
            Object.entries(TG_PREFS).forEach(([k, id]) => {
                const el = document.getElementById(id);
                if (el) el.checked = !!s.prefs[k];
            });
            const badge = document.getElementById("telegram-status-badge");
            if (badge) {
                badge.className = "badge " + (s.active ? "text-bg-success" : s.configured ? "text-bg-warning" : "text-bg-secondary");
                badge.textContent = s.active ? "Enabled" : s.configured ? "Set TELEGRAM_ENABLED=true" : "Not Configured";
            }
            const info = document.getElementById("tg-chat-info");
            if (info) info.textContent = s.configured ? `Chat ID: ${s.chat_id}` : "Add your bot token and chat id to .env, then restart the server.";
        } catch (err) { console.error("Telegram status failed:", err); }
    }

    async function saveTelegram() {
        const body = {};
        Object.entries(TG_PREFS).forEach(([k, id]) => { body[k] = document.getElementById(id).checked; });
        try {
            await api("/api/telegram/prefs", { method: "PUT", body: JSON.stringify(body) });
            showToast("Saved", "Telegram preferences saved", "success");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function testTelegram() {
        try {
            const r = await api("/api/telegram/test", { method: "POST" });
            if (r.ok) showToast("Telegram", "Test message sent - check your Telegram", "success");
            else showToast("Telegram failed", r.error || "unknown error", "danger");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    /* ---------- WebSocket ---------- */
    function connectWebSocket() {
        const protocol = window.location.protocol === "https:" ? "wss:" : "ws:";
        setWsStatus("connecting");
        ws = new WebSocket(`${protocol}//${window.location.host}/ws`);

        ws.onopen = () => {
            setWsStatus("connected");
            if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
            refreshAll();
        };
        ws.onmessage = (event) => {
            try { handleWsMessage(JSON.parse(event.data)); }
            catch (err) { console.error("Invalid WebSocket message:", err); }
        };
        ws.onclose = () => { setWsStatus("disconnected"); scheduleReconnect(); };
        ws.onerror = () => setWsStatus("disconnected");
    }

    function scheduleReconnect() {
        if (!reconnectTimer) {
            reconnectTimer = setTimeout(() => { reconnectTimer = null; connectWebSocket(); }, 3000);
        }
    }

    function setWsStatus(state) {
        const badge = document.getElementById("ws-status-badge");
        if (!badge) return;
        badge.classList.remove("text-bg-success", "text-bg-danger", "text-bg-secondary");
        const map = {
            connected: ["text-bg-success", "Live"],
            disconnected: ["text-bg-danger", "Reconnecting..."],
            connecting: ["text-bg-secondary", "Connecting..."],
        };
        badge.classList.add(map[state][0]);
        badge.innerHTML = `<i class="bi bi-circle-fill status-dot"></i><span>${map[state][1]}</span>`;
    }

    function handleWsMessage(payload) {
        if (payload.type === "command_update") {
            const c = payload.command;
            const labels = {
                ALGO_ON: "Algo ON",
                ALGO_OFF: "Algo OFF",
                CLOSE_ALL: "Close All Trades",
                SET_ALL_SL: "Set All SL",
                SET_CYCLE_TARGET: "Cycle Target",
            };
            const label = labels[c.type] || c.type;
            const what = `${payload.terminal_name}: ${label}${c.message ? " - " + c.message : ""}`;
            if (c.status === "executed") showToast("Command executed", what, "success");
            else if (c.status === "failed") showToast("Command failed", what, "danger");
            else if (c.status === "expired") showToast("Command expired", what, "warning");
        }
        if (payload.type === "price_alert_triggered" && payload.alert) {
            const a = payload.alert;
            const cond = a.condition === "above" ? ">=" : "<=";
            if (a.notify !== "telegram") {
                showToast("🔔 Price Alert Hit!", `${a.symbol} ${cond} ${a.target_price} (at ${a.triggered_price})`, "warning");
                playAlertBeep();
            }
            fetchAlerts();
            fetchAlertHistory();
            fetchDashboardSummary();
            loadLogs();
        }
        if (payload.type === "ticks") {
            payload.ticks.forEach((t) => {
                if (t.symbol in livePrices) {
                    const term = terminals.find((x) => x.id === t.terminal_id);
                    livePrices[t.symbol] = { ...t, live: true, terminal_name: term ? term.name : livePrices[t.symbol].terminal_name };
                }
                alerts.forEach((a) => {
                    if (a.symbol === t.symbol) a.live_price = t.bid;
                });
            });
            renderPrices();
            renderAlerts();
        }
        if (payload.type === "terminal_update" && payload.terminal) {
            const idx = terminals.findIndex((t) => t.id === payload.terminal.id);
            if (idx >= 0) terminals[idx] = payload.terminal; else terminals.push(payload.terminal);
            renderTerminals();
            updateTerminalStats();
            if (payload.event === "disconnected") {
                showToast("Terminal Disconnected", payload.terminal.name, "danger");
            } else if (payload.event === "connected") {
                showToast("Terminal Connected", payload.terminal.name, "success");
            }
        }
    }

    /* ---------- API helper ---------- */
    async function api(url, options = {}) {
        const opts = { headers: { "Content-Type": "application/json" }, ...options };
        const res = await fetch(url, opts);
        if (!res.ok) {
            let msg = res.statusText;
            try { const j = await res.json(); msg = typeof j.detail === "string" ? j.detail : JSON.stringify(j.detail); } catch (_) {}
            throw new Error(msg);
        }
        return res.json();
    }

    async function fetchPrices() {
        try {
            const rows = await api("/api/prices");
            Object.keys(livePrices).forEach((k) => delete livePrices[k]);
            rows.forEach((t) => { livePrices[t.symbol] = t; });
            renderPrices();
        } catch (err) { console.error("Prices failed:", err); }
    }

    function renderPrices() {
        const box = document.getElementById("live-prices");
        const items = Object.values(livePrices).sort((a, b) => a.symbol.localeCompare(b.symbol));
        if (!items.length) {
            box.innerHTML = '<div class="col-12 text-secondary small">No symbols yet. Add one above (e.g. XAUUSD).</div>';
            return;
        }
        box.innerHTML = items.map((t) => {
            const hasPrice = t.bid !== null && t.bid !== undefined;
            const badge = !hasPrice ? '<span class="badge text-bg-secondary">waiting</span>'
                : t.live ? '<span class="badge text-bg-success">live</span>' : '<span class="badge text-bg-warning">stale</span>';
            return `<div class="col-6 col-md-4 col-xl-3"><div class="border border-subtle rounded p-2 h-100 ${hasPrice && !t.live ? "opacity-50" : ""}">
                <div class="d-flex justify-content-between align-items-center">
                    <span class="fw-semibold">${esc(t.symbol)}</span>
                    <span>${badge} <button class="btn btn-sm btn-link text-danger p-0 ms-1" data-remove-symbol="${esc(t.symbol)}" title="Remove"><i class="bi bi-x-lg"></i></button></span>
                </div>
                <div class="fs-5 fw-bold">${hasPrice ? t.bid : "—"}</div>
                <div class="small text-secondary">${hasPrice ? `Ask ${t.ask} · ${esc(t.terminal_name || "")}` : "Waiting for a connected terminal…"}</div>
            </div></div>`;
        }).join("");
    }

    async function addSymbol(e) {
        e.preventDefault();
        const input = document.getElementById("watch-symbol");
        try {
            await api("/api/watchlist", { method: "POST", body: JSON.stringify({ symbol: input.value }) });
            input.value = "";
            await fetchPrices();
            showToast("Symbol added", "Terminals will start streaming it within a few seconds", "success");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function removeSymbol(e) {
        const btn = e.target.closest("[data-remove-symbol]");
        if (!btn) return;
        try {
            await api(`/api/watchlist/${encodeURIComponent(btn.dataset.removeSymbol)}`, { method: "DELETE" });
            await fetchPrices();
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    /* ---------- Summary ---------- */
    function formatSigned(val, currency = "") {
        const n = Number(val || 0);
        const sign = n > 0 ? "+" : n < 0 ? "-" : "";
        const cur = currency ? ` ${esc(currency)}` : "";
        return `${sign}${Math.abs(n).toFixed(2)}${cur}`;
    }

    function pnlClass(val) {
        const n = Number(val || 0);
        if (n > 0) return "pnl-pos";
        if (n < 0) return "pnl-neg";
        return "pnl-zero";
    }

    function renderOverviewMetric(id, val) {
        const el = document.getElementById(id);
        if (!el) return;
        el.textContent = formatSigned(val);
        el.classList.remove("pnl-pos", "pnl-neg", "pnl-zero");
        el.classList.add(pnlClass(val));
    }

    async function fetchDashboardSummary() {
        try {
            const data = await api("/api/dashboard/summary");
            setText("stat-connected", data.connected_terminals);
            setText("stat-total-terminals", data.total_terminals);
            setText("stat-algo-active", data.algo_enabled_count);
            setText("stat-active-alerts", data.active_alerts);
            setText("stat-triggered-alerts", data.triggered_alerts_today);
            renderOverviewMetric("stat-total-floating", data.total_floating_pnl);
            renderOverviewMetric("stat-total-sl-risk", data.total_sl_risk);
        } catch (err) { console.error("Summary failed:", err); }
    }

    function updateTerminalStats() {
        const connected = terminals.filter((t) => t.is_connected);
        setText("stat-total-terminals", terminals.length);
        setText("stat-connected", connected.length);
        setText("stat-algo-active", connected.filter((t) => t.algo_enabled).length);
        const totalFloat = connected.reduce((acc, t) => acc + Number(t.floating_pnl || 0), 0);
        const totalRisk = connected.reduce((acc, t) => acc + Number(t.sl_risk || 0), 0);
        renderOverviewMetric("stat-total-floating", totalFloat);
        renderOverviewMetric("stat-total-sl-risk", totalRisk);

        const trendEl = document.getElementById("stat-current-trend");
        if (trendEl) {
            const trends = [...new Set(connected.map((t) => (t.trend || "").toUpperCase()).filter(Boolean))];
            if (trends.length === 1 && trends[0] === "BUY") {
                trendEl.className = "badge text-bg-success";
                trendEl.innerHTML = '<i class="bi bi-graph-up-arrow me-1"></i>BUY Side';
            } else if (trends.length === 1 && trends[0] === "SELL") {
                trendEl.className = "badge text-bg-danger";
                trendEl.innerHTML = '<i class="bi bi-graph-down-arrow me-1"></i>SELL Side';
            } else if (trends.length > 1 || trends[0] === "MIXED") {
                trendEl.className = "badge text-bg-warning";
                trendEl.textContent = "MIXED";
            } else {
                trendEl.className = "badge text-bg-secondary";
                trendEl.textContent = "—";
            }
        }
    }

    /* ---------- Terminals ---------- */
    async function fetchTerminals() {
        try {
            terminals = await api("/api/terminals");
            renderTerminals();
            updateTerminalStats();
        } catch (err) { console.error("Terminals failed:", err); }
    }

    function esc(s) {
        const d = document.createElement("div");
        d.textContent = s ?? "";
        return d.innerHTML;
    }

    function timeAgo(iso) {
        if (!iso) return "Never";
        const sec = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 1000));
        if (sec < 60) return `${sec}s ago`;
        if (sec < 3600) return `${Math.floor(sec / 60)}m ago`;
        if (sec < 86400) return `${Math.floor(sec / 3600)}h ago`;
        return `${Math.floor(sec / 86400)}d ago`;
    }

    let renderPending = false;

    function typingInTerminalCard() {
        const a = document.activeElement;
        return !!(a && a.matches && a.matches("[data-sl-input], [data-target-input]"));
    }

    function renderTerminals() {
        // Never rebuild the cards while the user is typing a SL / target price:
        // a re-render would drop focus and eat the keystrokes.
        if (typingInTerminalCard()) { renderPending = true; return; }
        renderPending = false;
        const list = document.getElementById("terminals-list");
        if (!list) return;
        // Preserve any SL inputs currently being typed by the user on mobile/desktop
        const savedSl = {};
        const savedTarget = {};
        list.querySelectorAll("[data-target-input]").forEach((inp) => {
            if (inp.value) savedTarget[inp.dataset.targetInput] = inp.value;
        });
        list.querySelectorAll("[data-sl-input]").forEach((inp) => {
            if (inp.value) savedSl[inp.dataset.slInput] = inp.value;
        });

        if (!terminals.length) {
            list.innerHTML = `<div class="col-12 text-center py-4 text-secondary">
                <i class="bi bi-plug fs-4 d-block mb-1"></i>
                No MT5 terminals registered yet. Click <strong>Register</strong> to add one.</div>`;
            return;
        }
        list.innerHTML = terminals.map((t) => {
            const conn = t.is_connected
                ? '<span class="badge text-bg-success"><i class="bi bi-circle-fill status-dot me-1"></i>Connected</span>'
                : '<span class="badge text-bg-danger"><i class="bi bi-circle-fill status-dot me-1"></i>Offline</span>';
            const algo = !t.is_connected
                ? '<span class="badge text-bg-secondary">Algo ?</span>'
                : t.algo_enabled ? '<span class="badge text-bg-success">Algo ON</span>' : '<span class="badge text-bg-warning">Algo OFF</span>';
            const tr = (t.trend || "").toUpperCase();
            const trendBadge = !t.is_connected ? ""
                : tr === "BUY" ? '<span class="badge text-bg-success"><i class="bi bi-graph-up-arrow me-1"></i>BUY Side</span>'
                : tr === "SELL" ? '<span class="badge text-bg-danger"><i class="bi bi-graph-down-arrow me-1"></i>SELL Side</span>'
                : tr === "MIXED" ? '<span class="badge text-bg-warning">BUY/SELL</span>'
                : '<span class="badge text-bg-secondary">FLAT</span>';
            const cur = t.currency || "";
            const floating = t.floating_pnl !== undefined && t.floating_pnl !== null
                ? Number(t.floating_pnl)
                : (Number(t.equity || 0) - Number(t.balance || 0));
            const slRisk = Number(t.sl_risk || 0);
            const openPos = Number(t.open_positions || 0);
            const noSl = Number(t.no_sl_positions || 0);
            const dis = t.is_connected ? "" : "disabled";

            const acctLine = t.account_login
                ? `<div class="small text-secondary">${esc(t.account_name)} (#${esc(t.account_login)}) · ${esc(t.broker)}</div>
                   <div class="small text-secondary">Bal: <strong class="text-light">${Number(t.balance).toFixed(2)} ${esc(cur)}</strong> · Eq: <strong class="text-light">${Number(t.equity).toFixed(2)}</strong> · ${timeAgo(t.last_heartbeat)}</div>`
                : `<div class="small text-secondary">Waiting for EA heartbeat…</div>`;

            const noSlBadge = noSl > 0
                ? `<span class="badge text-bg-warning ms-1" title="Open trades without SL">${noSl} no SL</span>`
                : "";

            // Expected result if price reaches the BUY / SELL cycle target or the Fast Flip trigger
            const exRows = [];
            const tgtRow = (label, px, pnl, n, color) => {
                if (!(Number(px) > 0)) return;
                const val = n > 0
                    ? `<strong class="${pnlClass(pnl)}">${formatSigned(pnl, cur)}</strong> <span class="text-secondary">(${n} trade${n > 1 ? "s" : ""})</span>`
                    : '<span class="text-secondary">no trades on this side</span>';
                exRows.push(`<div class="d-flex justify-content-between gap-2"><span class="${color}"><i class="bi bi-bullseye me-1"></i>${label} @ ${px}</span><span>${val}</span></div>`);
            };
            tgtRow("BUY target", t.tb_px, t.tb_pnl, Number(t.tb_n || 0), "text-success");
            tgtRow("SELL target", t.ts_px, t.ts_pnl, Number(t.ts_n || 0), "text-danger");
            if (Number(t.ff_px) > 0) {
                exRows.push(`<div class="d-flex justify-content-between gap-2"><span class="text-warning"><i class="bi bi-lightning-charge me-1"></i>If Fast Flip cuts @ ${t.ff_px}</span><strong class="${pnlClass(t.ff_pnl)}">${formatSigned(t.ff_pnl, cur)}</strong></div>`);
            }
            const expectedBox = (t.is_connected && exRows.length)
                ? `<div class="metric-box mt-2 small">${exRows.join("")}</div>` : "";

            return `<div class="col-12 col-xl-6">
                <div class="terminal-card ${t.is_connected ? "is-online" : "is-offline"} h-100 d-flex flex-column justify-content-between gap-3">
                    <div>
                        <div class="d-flex justify-content-between align-items-start gap-2 mb-2">
                            <div>
                                <div class="d-flex flex-wrap align-items-center gap-2">
                                    <span class="fs-6 fw-bold">${esc(t.name)}</span>
                                    ${conn}
                                    ${algo}
                                    ${trendBadge}
                                </div>
                                ${acctLine}
                            </div>
                            <div class="d-flex gap-1">
                                <button class="btn btn-sm btn-outline-secondary" data-action="edit" data-id="${t.id}" title="Edit"><i class="bi bi-pencil"></i></button>
                                <button class="btn btn-sm btn-outline-info" data-action="token" data-id="${t.id}" title="New token"><i class="bi bi-key"></i></button>
                                <button class="btn btn-sm btn-outline-danger" data-action="delete" data-id="${t.id}" title="Delete"><i class="bi bi-trash"></i></button>
                            </div>
                        </div>

                        <div class="row g-2">
                            <div class="col-6">
                                <div class="metric-box h-100">
                                    <div class="metric-label d-flex justify-content-between">
                                        <span>Floating P&amp;L</span>
                                        <span class="badge text-bg-dark border border-subtle">${openPos} open</span>
                                    </div>
                                    <div class="fs-4 fw-bold ${pnlClass(floating)}">${formatSigned(floating, cur)}</div>
                                </div>
                            </div>
                            <div class="col-6">
                                <div class="metric-box h-100">
                                    <div class="metric-label">SL Risk (If Hit) ${noSlBadge}</div>
                                    <div class="fs-4 fw-bold ${pnlClass(slRisk)}">${formatSigned(slRisk, cur)}</div>
                                </div>
                            </div>
                        </div>
                        ${expectedBox}
                    </div>

                    <div class="d-flex flex-column gap-2">
                        <div class="d-flex gap-2">
                            <button class="btn btn-success touch-btn flex-fill" data-action="algo-on" data-id="${t.id}" ${dis}>
                                <i class="bi bi-play-fill me-1"></i>Algo ON
                            </button>
                            <button class="btn btn-warning touch-btn flex-fill" data-action="algo-off" data-id="${t.id}" ${dis}>
                                <i class="bi bi-stop-fill me-1"></i>Algo OFF
                            </button>
                            <button class="btn btn-danger touch-btn flex-fill" data-action="close-all" data-id="${t.id}" ${dis}>
                                <i class="bi bi-x-octagon me-1"></i>Close All
                            </button>
                        </div>
                        <div class="input-group">
                            <input type="number" step="any" inputmode="decimal" class="form-control form-control-dark"
                                   data-sl-input="${t.id}" value="${esc(savedSl[t.id] || "")}"
                                   placeholder="SL price for all trades (0 = clear)" ${dis}>
                            <button class="btn btn-outline-danger touch-btn px-3" type="button" data-action="set-sl" data-id="${t.id}" ${dis}>
                                <i class="bi bi-shield-check me-1"></i>Set All SL
                            </button>
                        </div>
                        <div class="input-group">
                            <input type="number" step="any" inputmode="decimal" class="form-control form-control-dark"
                                   data-target-input="${t.id}-buy" value="${esc(savedTarget[t.id + "-buy"] || "")}"
                                   placeholder="BUY target price (0 = clear)" ${dis}>
                            <button class="btn btn-success touch-btn px-3" type="button" data-action="set-target" data-side="buy" data-id="${t.id}" ${dis}>
                                <i class="bi bi-bullseye me-1"></i>Set BUY Target
                            </button>
                        </div>
                        <div class="input-group">
                            <input type="number" step="any" inputmode="decimal" class="form-control form-control-dark"
                                   data-target-input="${t.id}-sell" value="${esc(savedTarget[t.id + "-sell"] || "")}"
                                   placeholder="SELL target price (0 = clear)" ${dis}>
                            <button class="btn btn-danger touch-btn px-3" type="button" data-action="set-target" data-side="sell" data-id="${t.id}" ${dis}>
                                <i class="bi bi-bullseye me-1"></i>Set SELL Target
                            </button>
                        </div>
                    </div>
                </div>
            </div>`;
        }).join("");
    }

    async function onTerminalAction(e) {
        const btn = e.target.closest("[data-action]");
        if (!btn) return;
        const id = Number(btn.dataset.id);
        const t = terminals.find((x) => x.id === id);
        try {
            if (btn.dataset.action === "delete") {
                if (!confirm(`Delete terminal "${t.name}"?`)) return;
                await api(`/api/terminals/${id}`, { method: "DELETE" });
                showToast("Deleted", t.name, "secondary");
            } else if (btn.dataset.action === "edit") {
                openTerminalModal(t);
                return;
            } else if (btn.dataset.action === "algo-on" || btn.dataset.action === "algo-off") {
                const enabled = btn.dataset.action === "algo-on";
                const r = await api(`/api/terminals/${id}/algo`, { method: "POST", body: JSON.stringify({ enabled }) });
                showToast("Algo command", algoStatusText(r.status, t.name, enabled), r.status === "already" ? "info" : "primary");
            } else if (btn.dataset.action === "close-all") {
                if (!confirm(`CLOSE ALL open trades on "${t.name}"?`)) return;
                const r = await api(`/api/terminals/${id}/close-all`, { method: "POST" });
                showToast("Close All", `${t.name}: ${r.status} — waiting for EA…`, "danger");
            } else if (btn.dataset.action === "set-sl") {
                const input = document.querySelector(`[data-sl-input="${id}"]`);
                const raw = input ? input.value.trim() : "";
                if (raw === "" || isNaN(Number(raw)) || Number(raw) < 0) {
                    showToast("Invalid SL", "Enter a valid SL price (or 0 to clear SL)", "warning");
                    return;
                }
                const sl = Number(raw);
                const msg = sl === 0
                    ? `Clear SL on ALL open trades in "${t.name}"?`
                    : `Set SL to ${sl} on ALL open trades in "${t.name}"?`;
                if (!confirm(msg)) return;
                const r = await api(`/api/terminals/${id}/set-sl`, { method: "POST", body: JSON.stringify({ sl }) });
                if (input) input.value = "";
                showToast("Set All SL", `${t.name}: ${r.status} (SL=${sl})`, "primary");
            } else if (btn.dataset.action === "set-target") {
                const side = btn.dataset.side === "sell" ? "sell" : "buy";
                const input = document.querySelector(`[data-target-input="${id}-${side}"]`);
                const raw = input ? input.value.trim() : "";
                if (raw === "" || isNaN(Number(raw)) || Number(raw) < 0) {
                    showToast("Invalid price", "Enter a valid target price (or 0 to clear)", "warning");
                    return;
                }
                const price = Number(raw);
                const r = await api(`/api/terminals/${id}/cycle-target`, { method: "POST", body: JSON.stringify({ price, side }) });
                if (input) input.value = "";
                showToast(`${side.toUpperCase()} Target`, `${t.name}: ${r.status} (${price === 0 ? "clear" : price})`, "success");
            } else if (btn.dataset.action === "token") {
                if (!confirm("Generate a new token? The EA must be updated with it.")) return;
                const r = await api(`/api/terminals/${id}/regenerate-token`, { method: "POST" });
                prompt("New token (copy it into the EA):", r.token);
            }
            await refreshAll();
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    function algoStatusText(status, name, enabled) {
        const word = enabled ? "ON" : "OFF";
        return {
            queued: `${name}: Algo ${word} sent, waiting for EA confirmation…`,
            duplicate: `${name}: Algo ${word} already in progress`,
            already: `${name}: Algo already ${word}`,
            disconnected: `${name}: disconnected, skipped`,
        }[status] || status;
    }

    let editingId = null;

    function openTerminalModal(t) {
        editingId = t ? t.id : null;
        document.getElementById("terminal-modal-title").textContent = t ? "Edit Terminal" : "Register MT5 Terminal";
        document.getElementById("terminal-submit").textContent = t ? "Save" : "Register";
        document.getElementById("terminal-name").value = t ? t.name : "";
        document.getElementById("terminal-path").value = t ? t.path : "";
        bootstrap.Modal.getOrCreateInstance(document.getElementById("terminalModal")).show();
    }

    async function masterAlgo(enabled) {
        if (!confirm(`Turn Algo ${enabled ? "ON" : "OFF"} for ALL connected terminals?`)) return;
        try {
            const r = await api("/api/algo/master", { method: "POST", body: JSON.stringify({ enabled }) });
            const s = r.summary;
            const parts = Object.entries(s).map(([k, v]) => `${v} ${k}`).join(", ");
            showToast("Master Algo " + (enabled ? "ON" : "OFF"), parts || "no terminals", "primary");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function masterCloseAll() {
        if (!confirm("EMERGENCY: Close ALL open trades on ALL connected terminals?")) return;
        try {
            const r = await api("/api/trades/close-all", { method: "POST" });
            const parts = Object.entries(r.summary).map(([k, v]) => `${v} ${k}`).join(", ");
            showToast("Master Close All", parts || "no terminals", "danger");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    async function masterCycleTarget(side) {
        const input = document.getElementById(side === "sell" ? "master-sell-target" : "master-buy-target");
        const raw = input ? input.value.trim() : "";
        if (raw === "" || isNaN(Number(raw)) || Number(raw) < 0) {
            showToast("Invalid price", `Enter a valid Master ${side.toUpperCase()} target price (or 0 to clear)`, "warning");
            return;
        }
        const price = Number(raw);
        const label = side.toUpperCase();
        const msg = price === 0
            ? `Clear ${label} Cycle Target on ALL connected terminals?`
            : `Set ${label} Cycle Target to ${price} on ALL connected terminals?`;
        if (!confirm(msg)) return;
        try {
            const r = await api("/api/algo/master-target", {
                method: "POST",
                body: JSON.stringify({ price, side }),
            });
            if (input) input.value = "";
            const parts = Object.entries(r.summary).map(([k, v]) => `${v} ${k}`).join(", ");
            showToast(`Master ${label} Target`, parts || "no terminals", side === "sell" ? "danger" : "success");
        } catch (err) { showToast("Error", err.message, "danger"); }
    }

    /* ---------- Handlers ---------- */
    function bindHandlers() {
        document.getElementById("terminals-list")?.addEventListener("click", onTerminalAction);
        document.getElementById("terminals-list")?.addEventListener("focusout", () => {
            setTimeout(() => { if (renderPending && !typingInTerminalCard()) renderTerminals(); }, 150);
        });
        document.getElementById("btn-log-refresh")?.addEventListener("click", loadLogs);
        document.getElementById("btn-log-clear")?.addEventListener("click", clearLogs);
        document.getElementById("log-level")?.addEventListener("change", loadLogs);

        document.getElementById("watch-form").addEventListener("submit", addSymbol);
        document.getElementById("live-prices").addEventListener("click", removeSymbol);
        document.getElementById("btn-master-on").addEventListener("click", () => masterAlgo(true));
        document.getElementById("btn-master-off").addEventListener("click", () => masterAlgo(false));
        document.getElementById("btn-master-close-all")?.addEventListener("click", masterCloseAll);
        document.getElementById("btn-master-buy-target")?.addEventListener("click", () => masterCycleTarget("buy"));
        document.getElementById("btn-master-sell-target")?.addEventListener("click", () => masterCycleTarget("sell"));
        document.getElementById("btn-add-terminal")?.addEventListener("click", () => openTerminalModal(null));

        const modalEl = document.getElementById("terminalModal");
        modalEl.addEventListener("hidden.bs.modal", () => {
            document.getElementById("terminal-form").classList.remove("d-none");
            document.getElementById("token-result").classList.add("d-none");
            document.getElementById("terminal-name").value = "";
            document.getElementById("terminal-path").value = "";
            editingId = null;
        });

        document.getElementById("terminal-form").addEventListener("submit", async (e) => {
            e.preventDefault();
            const name = document.getElementById("terminal-name").value.trim();
            const path = document.getElementById("terminal-path").value.trim();
            try {
                if (editingId) {
                    await api(`/api/terminals/${editingId}`, { method: "PUT", body: JSON.stringify({ name, path }) });
                    bootstrap.Modal.getInstance(modalEl).hide();
                    showToast("Saved", name, "success");
                } else {
                    const t = await api("/api/terminals", { method: "POST", body: JSON.stringify({ name, path }) });
                    document.getElementById("token-value").value = t.token;
                    document.getElementById("terminal-form").classList.add("d-none");
                    document.getElementById("token-result").classList.remove("d-none");
                }
                await refreshAll();
            } catch (err) { showToast("Error", err.message, "danger"); }
        });

        document.getElementById("btn-copy-token").addEventListener("click", () => {
            const input = document.getElementById("token-value");
            input.select();
            navigator.clipboard?.writeText(input.value);
            showToast("Copied", "Token copied to clipboard", "success");
        });

        const form = document.getElementById("price-alert-form");
        if (form) form.addEventListener("submit", createAlert);
        document.getElementById("alerts-table-body")?.addEventListener("click", onAlertAction);
        document.getElementById("btn-refresh-history")?.addEventListener("click", fetchAlertHistory);
        document.getElementById("btn-clear-history")?.addEventListener("click", clearAlertHistory);
        document.getElementById("btn-save-telegram")?.addEventListener("click", saveTelegram);
        document.getElementById("btn-test-telegram")?.addEventListener("click", testTelegram);
        document.querySelectorAll("[data-phase]").forEach((btn) => {
            btn.addEventListener("click", () => {
                showToast("Upcoming Feature", `This control will be wired in Phase ${btn.dataset.phase}.`, "info");
            });
        });
    }

    function setText(id, value) {
        const el = document.getElementById(id);
        if (el) el.textContent = value;
    }

    function showToast(title, message, variant = "primary") {
        const container = document.getElementById("toast-container");
        if (!container) return;
        const toastEl = document.createElement("div");
        toastEl.className = `toast align-items-center text-bg-${variant} border-0`;
        toastEl.setAttribute("role", "alert");
        toastEl.innerHTML = `<div class="d-flex"><div class="toast-body"><strong>${esc(title)}:</strong> ${esc(message)}</div>
            <button type="button" class="btn-close btn-close-white me-2 m-auto" data-bs-dismiss="toast"></button></div>`;
        container.appendChild(toastEl);
        new bootstrap.Toast(toastEl, { delay: 3500 }).show();
        toastEl.addEventListener("hidden.bs.toast", () => toastEl.remove());
    }

    return { init, showToast };
})();

document.addEventListener("DOMContentLoaded", DashboardApp.init);
