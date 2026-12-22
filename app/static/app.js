// Front end for the fare API. Every action is an async fetch call (AJAX); the page never reloads.
"use strict";

const state = {
  riderType: "FULL",
  product: "SINGLE_RIDE",
  quantity: 1,
  payment: "CASH",
  reloadAmount: 10,
  products: [],
  riderTypes: [],
};

const $ = (id) => document.getElementById(id);
const money = (n) => (n == null ? "—" : `$${Number(n).toFixed(2)}`);
const escapeHtml = (s) =>
  String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const formatCard = (num) => num.replace(/(\d{4})(?=\d)/g, "$1 ");

async function api(path, options = {}) {
  const response = await fetch(`/api${path}`, {
    headers: { "Content-Type": "application/json" },
    ...options,
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || `Request failed (${response.status})`);
  return data;
}

function showMessage(id, text, kind = "ok") {
  const el = $(id);
  el.textContent = text;
  el.className = `message ${kind}`;
}

function setActive(container, button) {
  container.querySelectorAll("button").forEach((b) => b.classList.toggle("active", b === button));
}

// ---------- Ticket machine ----------

async function loadReferenceData() {
  const [machines, riderTypes, products] = await Promise.all([
    api("/machines"), api("/rider-types"), api("/products"),
  ]);

  $("machine").innerHTML = machines
    .map((m) => `<option value="${m.machine_id}" ${m.status !== "ACTIVE" ? "data-down" : ""}>
        ${m.machine_id} · ${escapeHtml(m.station_name)}${m.status !== "ACTIVE" ? " (out of service)" : ""}</option>`)
    .join("");

  state.riderTypes = riderTypes;
  $("rider-types").innerHTML = riderTypes
    .map((r) => `<button type="button" data-code="${r.code}" title="${escapeHtml(r.label)}"
        class="${r.code === state.riderType ? "active" : ""}">${escapeHtml(r.label.split(" (")[0])}</button>`)
    .join("");

  state.products = products.filter((p) => p.product_type !== "CARD_RELOAD");
  renderProducts();
}

function renderProducts() {
  const discount = state.riderTypes.find((r) => r.code === state.riderType)?.discount_pct ?? 0;
  $("products").innerHTML = state.products
    .map((p) => {
      const price = Math.round(p.base_price * (100 - discount)) / 100;
      return `<button type="button" class="product ${p.code === state.product ? "active" : ""}" data-code="${p.code}">
          <span>${escapeHtml(p.name)}</span>
          <strong>${money(price)}</strong>
          ${discount ? `<s>${money(p.base_price)}</s>` : ""}
        </button>`;
    })
    .join("");
}

// The total always comes from fare_pkg.calc_fare on the server, so the page never does fare math itself.
let quoteRequest = 0;
async function refreshQuote() {
  const requestId = ++quoteRequest;
  $("qty").textContent = state.quantity;
  try {
    const params = new URLSearchParams({ product: state.product, rider_type: state.riderType, quantity: state.quantity });
    const q = await api(`/quote?${params}`);
    if (requestId !== quoteRequest) return; // a newer quote is on its way
    $("quote-total").textContent = money(q.total);
    $("quote-detail").textContent = `${q.quantity} × ${money(q.unit_price)}`;
  } catch (err) {
    $("quote-total").textContent = "—";
    $("quote-detail").textContent = err.message;
  }
}

async function completeSale() {
  const button = $("buy-btn");
  button.disabled = true;
  try {
    const body = {
      machine_id: $("machine").value,
      product_code: state.product,
      rider_type: state.riderType,
      quantity: state.quantity,
      payment_method: state.payment,
    };
    if (state.payment === "FARE_CARD") body.card_number = $("pay-card").value.trim();
    const sale = await api("/sales", { method: "POST", body });
    showMessage("buy-msg",
      `Sale #${sale.sale_id}: ${sale.quantity} × ${sale.product_name} (${sale.rider_type.toLowerCase()}) for ${money(sale.total_amount)}`);
    await Promise.all([loadSales(), loadReport(), maybeRefreshCard(sale.card_number)]);
  } catch (err) {
    showMessage("buy-msg", err.message, "error");
  } finally {
    button.disabled = false;
  }
}

// ---------- Fare cards ----------

async function lookupCard(number) {
  try {
    const card = await api(`/cards/${encodeURIComponent(number)}`);
    $("card-view").classList.remove("hidden");
    $("card-display").textContent = formatCard(card.card_number);
    $("card-rider").textContent = card.rider_label.split(" (")[0];
    $("card-state").textContent = card.status;
    $("card-state").className = card.status === "ACTIVE" ? "" : "blocked";
    $("card-balance").textContent = money(card.balance);
    $("card-activity").innerHTML = card.recent_activity.length
      ? card.recent_activity.map((s) => `<li>
          <span>${escapeHtml(s.product_name)} · ${new Date(s.sold_at).toLocaleString()}</span>
          <strong class="${s.status === "REFUNDED" ? "muted" : ""}">
            ${s.product_code === "CARD_RELOAD" ? "+" : "−"}${money(s.total_amount)}${s.status === "REFUNDED" ? " (refunded)" : ""}</strong>
        </li>`).join("")
      : "<li class='muted'>No activity yet</li>";
    $("card-msg").textContent = "";
  } catch (err) {
    $("card-view").classList.add("hidden");
    showMessage("card-msg", err.message, "error");
  }
}

async function maybeRefreshCard(number) {
  if (number && number === $("card-number").value.trim()) await lookupCard(number);
}

async function reloadCard() {
  const number = $("card-number").value.trim();
  try {
    const result = await api(`/cards/${number}/reload`, {
      method: "POST",
      body: { amount: state.reloadAmount, machine_id: $("machine").value, payment_method: "DEBIT" },
    });
    showMessage("card-msg", `Added ${money(result.amount)}. New balance ${money(result.new_balance)}.`);
    await Promise.all([lookupCard(number), loadSales(), loadReport()]);
  } catch (err) {
    showMessage("card-msg", err.message, "error");
  }
}

async function issueCard() {
  try {
    const card = await api("/cards", { method: "POST", body: { rider_type: state.riderType } });
    $("card-number").value = card.card_number;
    await lookupCard(card.card_number);
    showMessage("card-msg", `Issued ${state.riderType.toLowerCase()} card ${formatCard(card.card_number)}.`);
  } catch (err) {
    showMessage("card-msg", err.message, "error");
  }
}

// ---------- Sales and reports ----------

async function loadSales() {
  const sales = await api("/sales?limit=12");
  $("sales-body").innerHTML = sales.length
    ? sales.map((s) => `<tr class="${s.status === "REFUNDED" ? "refunded" : ""}">
        <td>${s.sale_id}</td>
        <td>${new Date(s.sold_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}</td>
        <td>${s.machine_id}</td>
        <td>${escapeHtml(s.product_name)}</td>
        <td>${s.rider_type.toLowerCase()}</td>
        <td>${s.quantity}</td>
        <td>${s.payment_method.replace("_", " ").toLowerCase()}</td>
        <td class="num">${money(s.total_amount)}</td>
        <td><span class="badge ${s.status.toLowerCase()}">${s.status.toLowerCase()}</span></td>
        <td>${s.status === "COMPLETED" ? `<button type="button" class="link" data-refund="${s.sale_id}">Refund</button>` : ""}</td>
      </tr>`).join("")
    : `<tr><td colspan="10" class="muted">No sales yet. Complete a sale above.</td></tr>`;
}

async function refundSale(id) {
  try {
    const result = await api(`/sales/${id}/refund`, { method: "POST" });
    showMessage("buy-msg", `Refunded ${money(result.refunded_amount)} for sale #${id}.`);
    await Promise.all([loadSales(), loadReport(), maybeRefreshCard(result.sale.card_number)]);
  } catch (err) {
    showMessage("buy-msg", err.message, "error");
  }
}

function bars(rows, labelKey, valueKey) {
  const max = Math.max(...rows.map((r) => r[valueKey]), 0);
  if (!rows.length) return "<p class='muted'>No sales on this day.</p>";
  return rows.map((r) => `<div class="bar-row">
      <span>${escapeHtml(String(r[labelKey]).replace("_", " ").toLowerCase())}</span>
      <div class="bar"><i style="width:${max ? (r[valueKey] / max) * 100 : 0}%"></i></div>
      <strong>${money(r[valueKey])}</strong>
    </div>`).join("");
}

async function loadReport() {
  const report = await api(`/reports/daily?date=${$("report-date").value}`);
  $("r-revenue").textContent = money(report.total_revenue);
  $("r-sales").textContent = report.total_sales;
  $("r-refunds").textContent = report.total_refunds;
  $("r-stations").innerHTML = bars(report.by_station, "station_name", "revenue");
  $("r-payments").innerHTML = bars(report.by_payment_method, "payment_method", "revenue");
}

// ---------- Wiring ----------

function wireEvents() {
  $("rider-types").addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    state.riderType = b.dataset.code;
    setActive($("rider-types"), b);
    renderProducts();
    refreshQuote();
  });
  $("products").addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    state.product = b.dataset.code;
    setActive($("products"), b);
    refreshQuote();
  });
  $("qty-down").addEventListener("click", () => { state.quantity = Math.max(1, state.quantity - 1); refreshQuote(); });
  $("qty-up").addEventListener("click", () => { state.quantity = Math.min(10, state.quantity + 1); refreshQuote(); });
  $("payment").addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    state.payment = b.dataset.method;
    setActive($("payment"), b);
    $("pay-card").classList.toggle("hidden", state.payment !== "FARE_CARD");
  });
  $("buy-btn").addEventListener("click", completeSale);

  $("card-form").addEventListener("submit", (e) => { e.preventDefault(); lookupCard($("card-number").value.trim()); });
  $("reload-amounts").addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    state.reloadAmount = Number(b.dataset.amount);
    setActive($("reload-amounts"), b);
  });
  $("reload-btn").addEventListener("click", reloadCard);
  $("issue-btn").addEventListener("click", issueCard);

  $("sales-body").addEventListener("click", (e) => {
    const id = e.target.dataset.refund;
    if (id) refundSale(id);
  });
  $("refresh-sales").addEventListener("click", loadSales);
  $("report-date").addEventListener("change", loadReport);
}

async function init() {
  // Daily totals are grouped by the database's calendar day.
  $("report-date").value = new Date().toISOString().slice(0, 10);
  wireEvents();
  try {
    await api("/health");
    $("db-status").textContent = "Oracle database connected";
    $("db-status").classList.add("up");
    await loadReferenceData();
    await Promise.all([refreshQuote(), loadSales(), loadReport(), lookupCard($("card-number").value)]);
  } catch (err) {
    $("db-status").textContent = `API unavailable: ${err.message}`;
    $("db-status").classList.add("down");
  }
}

init();
