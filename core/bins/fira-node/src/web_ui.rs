// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Built-in zero-dependency "Flame Cinema" Web Dashboard & Browser Player (`PRD NOD-05`).
//!
//! Served directly at `GET /` (and `GET /web`) with strict security headers, zero external
//! CDN resources, strict DOM-only XSS-safe rendering (no `innerHTML` with untrusted text),
//! and `sessionStorage`-only Bearer token authentication support.

use axum::body::Body;
use axum::http::{header, HeaderName, HeaderValue, StatusCode};
use axum::response::Response;

/// Content-Security-Policy applied to the built-in Web Dashboard.
pub const WEB_UI_CSP: &str = "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self' ws: wss:; object-src 'none'; base-uri 'self'; frame-ancestors 'none'; form-action 'self'";

/// Self-contained Flame Cinema HTML/CSS/JS dashboard document.
pub const DASHBOARD_HTML: &str = r##"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="dark">
<title>Fira Node · Flame Cinema</title>
<style>
:root {
  --bg: #0A080C;
  --surface: #14101A;
  --surface-2: #1D1726;
  --surface-3: #261F33;
  --border: #2E253D;
  --text: #F5F2FA;
  --muted: #A69BB8;
  --accent: #FF6B1A;
  --accent-hover: #FF8542;
  --accent-glow: rgba(255, 107, 26, 0.24);
  --ok: #2EC4B6;
  --warn: #F4A261;
  --danger: #E63946;
  --radius: 12px;
  --shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: radial-gradient(circle at 12% 0%, rgba(255, 107, 26, 0.14), transparent 36%),
              radial-gradient(circle at 88% 12%, rgba(155, 93, 229, 0.12), transparent 32%),
              var(--bg);
  color: var(--text);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
  min-height: 100vh;
  line-height: 1.45;
}
button, input, select {
  font: inherit;
  color: inherit;
}
button {
  cursor: pointer;
  border: 1px solid var(--border);
  background: var(--surface-2);
  border-radius: 9px;
  padding: 8px 14px;
  transition: background 0.15s ease, border-color 0.15s ease, transform 0.12s ease;
}
button:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: rgba(255, 107, 26, 0.55);
}
button:disabled {
  opacity: 0.5;
  cursor: not-allowed;
}
.btn-primary {
  background: linear-gradient(135deg, var(--accent), #E55200);
  border-color: var(--accent);
  color: #fff;
  font-weight: 600;
  box-shadow: 0 4px 16px var(--accent-glow);
}
.btn-primary:hover:not(:disabled) {
  background: linear-gradient(135deg, var(--accent-hover), var(--accent));
}
.btn-danger {
  background: rgba(230, 57, 70, 0.15);
  border-color: rgba(230, 57, 70, 0.45);
  color: #FF8C94;
}
.btn-danger:hover:not(:disabled) {
  background: rgba(230, 57, 70, 0.28);
  border-color: var(--danger);
}
.btn-ghost {
  background: transparent;
  border-color: var(--border);
}
.app-header {
  position: sticky;
  top: 0;
  z-index: 20;
  backdrop-filter: blur(14px);
  background: rgba(10, 8, 12, 0.86);
  border-bottom: 1px solid var(--border);
}
.header-inner {
  max-width: 1360px;
  margin: 0 auto;
  padding: 12px 20px;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.brand {
  display: flex;
  align-items: center;
  gap: 11px;
}
.brand-mark {
  width: 36px;
  height: 36px;
  border-radius: 10px;
  background: linear-gradient(135deg, #FF6B1A, #B52B00);
  display: grid;
  place-items: center;
  box-shadow: 0 0 22px var(--accent-glow);
  flex-shrink: 0;
}
.brand-title {
  font-weight: 700;
  font-size: 1.05rem;
  letter-spacing: 0.02em;
}
.brand-sub {
  font-size: 0.74rem;
  color: var(--muted);
}
.header-controls {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
}
.pill {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 6px 11px;
  border-radius: 999px;
  background: var(--surface);
  border: 1px solid var(--border);
  font-size: 0.82rem;
  color: var(--muted);
}
.dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: var(--muted);
}
.dot.ok { background: var(--ok); box-shadow: 0 0 8px rgba(46, 196, 182, 0.7); }
.dot.err { background: var(--danger); box-shadow: 0 0 8px rgba(230, 57, 70, 0.7); }
.profile-bar {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 10px;
  padding: 4px 8px;
}
.avatar-dot {
  width: 24px;
  height: 24px;
  border-radius: 50%;
  display: inline-grid;
  place-items: center;
  font-size: 0.74rem;
  font-weight: 700;
  color: #fff;
  flex-shrink: 0;
}
.profile-select {
  background: transparent;
  border: none;
  outline: none;
  padding: 4px 6px;
  font-size: 0.88rem;
  min-width: 110px;
}
.profile-select option {
  background: var(--surface);
  color: var(--text);
}
.nav-tabs {
  max-width: 1360px;
  margin: 0 auto;
  padding: 0 20px;
  display: flex;
  gap: 6px;
  overflow-x: auto;
}
.tab-btn {
  border: none;
  border-bottom: 2px solid transparent;
  border-radius: 8px 8px 0 0;
  background: transparent;
  color: var(--muted);
  padding: 10px 16px;
  font-weight: 600;
  font-size: 0.9rem;
  white-space: nowrap;
}
.tab-btn.active {
  color: var(--text);
  border-bottom-color: var(--accent);
  background: rgba(255, 107, 26, 0.08);
}
.container {
  max-width: 1360px;
  margin: 0 auto;
  padding: 20px;
}
.tab-panel { display: none; }
.tab-panel.active { display: block; }
.toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 18px;
}
.search-box {
  flex: 1 1 260px;
  max-width: 440px;
  display: flex;
  gap: 8px;
}
.input {
  width: 100%;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 9px;
  padding: 9px 12px;
  outline: none;
}
.input:focus {
  border-color: var(--accent);
  box-shadow: 0 0 0 3px var(--accent-glow);
}
.chip-group {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.chip {
  padding: 7px 14px;
  border-radius: 999px;
  font-size: 0.84rem;
  background: var(--surface);
  border: 1px solid var(--border);
  color: var(--muted);
}
.chip.active {
  background: rgba(255, 107, 26, 0.16);
  border-color: var(--accent);
  color: var(--text);
  font-weight: 600;
}
.section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin: 18px 0 12px;
}
.section-title {
  margin: 0;
  font-size: 1.05rem;
  font-weight: 700;
}
.poster-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(172px, 1fr));
  gap: 16px;
}
.continue-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
  gap: 14px;
  margin-bottom: 24px;
}
.poster-card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: var(--radius);
  overflow: hidden;
  display: flex;
  flex-direction: column;
  text-align: left;
  padding: 0;
  transition: transform 0.16s ease, border-color 0.16s ease, box-shadow 0.16s ease;
}
.poster-card:hover {
  transform: translateY(-3px);
  border-color: var(--accent);
  box-shadow: 0 10px 26px rgba(255, 107, 26, 0.18);
}
.poster-art {
  position: relative;
  aspect-ratio: 2 / 3;
  background: linear-gradient(155deg, #251B35 0%, #140F1C 58%, #2E170F 100%);
  padding: 12px;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
}
.continue-card .poster-art {
  aspect-ratio: 16 / 9;
}
.badge-row {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.badge {
  display: inline-flex;
  align-items: center;
  padding: 2px 7px;
  border-radius: 6px;
  font-size: 0.7rem;
  font-weight: 700;
  background: rgba(10, 8, 12, 0.78);
  border: 1px solid rgba(255, 255, 255, 0.14);
  color: var(--text);
}
.badge.accent {
  background: rgba(255, 107, 26, 0.2);
  border-color: rgba(255, 107, 26, 0.55);
  color: #FFA06B;
}
.badge.ok {
  background: rgba(46, 196, 182, 0.18);
  border-color: rgba(46, 196, 182, 0.5);
  color: #7BE6DC;
}
.badge.warn {
  background: rgba(244, 162, 97, 0.18);
  border-color: rgba(244, 162, 97, 0.5);
  color: #FFCA99;
}
.poster-monogram {
  font-size: 2rem;
  font-weight: 800;
  color: rgba(255, 255, 255, 0.16);
  letter-spacing: 0.04em;
  align-self: center;
}
.progress-track {
  height: 4px;
  width: 100%;
  background: rgba(255, 255, 255, 0.12);
  border-radius: 999px;
  overflow: hidden;
}
.progress-fill {
  height: 100%;
  background: var(--accent);
}
.poster-body {
  padding: 11px 12px 12px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.poster-title {
  font-weight: 600;
  font-size: 0.92rem;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.poster-meta {
  font-size: 0.78rem;
  color: var(--muted);
  display: flex;
  justify-content: space-between;
  gap: 6px;
}
.stats-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(175px, 1fr));
  gap: 12px;
  margin-bottom: 20px;
}
.card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: var(--radius);
  padding: 16px;
  box-shadow: var(--shadow);
}
.stat-label {
  font-size: 0.78rem;
  color: var(--muted);
  text-transform: uppercase;
  letter-spacing: 0.05em;
}
.stat-value {
  font-size: 1.55rem;
  font-weight: 800;
  margin-top: 6px;
}
.split-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(320px, 1fr));
  gap: 16px;
}
.list-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.88rem;
}
.list-table th, .list-table td {
  text-align: left;
  padding: 9px 10px;
  border-bottom: 1px solid var(--border);
}
.list-table th {
  color: var(--muted);
  font-weight: 600;
  font-size: 0.78rem;
  text-transform: uppercase;
}
.profiles-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(230px, 1fr));
  gap: 14px;
  margin-bottom: 20px;
}
.profile-card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: var(--radius);
  padding: 15px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.profile-card.current {
  border-color: var(--accent);
  box-shadow: 0 0 0 2px var(--accent-glow);
}
.profile-card-top {
  display: flex;
  align-items: center;
  gap: 11px;
}
.avatar-lg {
  width: 42px;
  height: 42px;
  border-radius: 50%;
  display: grid;
  place-items: center;
  font-weight: 800;
  color: #fff;
  flex-shrink: 0;
}
.card-actions {
  display: flex;
  gap: 8px;
  margin-top: auto;
}
.empty-state {
  padding: 36px 20px;
  text-align: center;
  color: var(--muted);
  background: var(--surface);
  border: 1px dashed var(--border);
  border-radius: var(--radius);
}
.toast {
  position: fixed;
  right: 18px;
  bottom: 18px;
  z-index: 60;
  background: var(--surface-2);
  border: 1px solid var(--accent);
  color: var(--text);
  padding: 11px 16px;
  border-radius: 10px;
  box-shadow: var(--shadow);
  display: none;
  max-width: 380px;
  font-size: 0.88rem;
}
.toast.show { display: block; }
.modal-backdrop {
  position: fixed;
  inset: 0;
  z-index: 50;
  background: rgba(6, 4, 8, 0.78);
  backdrop-filter: blur(6px);
  display: none;
  align-items: center;
  justify-content: center;
  padding: 16px;
}
.modal-backdrop.open { display: flex; }
.modal {
  width: 100%;
  max-width: 520px;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 14px;
  padding: 20px;
  box-shadow: var(--shadow);
  max-height: 92vh;
  overflow-y: auto;
}
.modal.modal-wide { max-width: 880px; }
.modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 14px;
}
.modal-title { margin: 0; font-size: 1.1rem; }
.form-group {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin-bottom: 12px;
}
.form-group label {
  font-size: 0.84rem;
  color: var(--muted);
}
.form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.swatch-row {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
}
.swatch {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  border: 2px solid transparent;
  padding: 0;
}
.swatch.selected {
  border-color: #fff;
  transform: scale(1.1);
}
.video-stage {
  width: 100%;
  background: #000;
  border-radius: 10px;
  overflow: hidden;
  border: 1px solid var(--border);
  margin-bottom: 12px;
}
.video-stage video {
  width: 100%;
  max-height: 56vh;
  display: block;
}
.muted { color: var(--muted); }
.kv-list {
  display: grid;
  grid-template-columns: 160px 1fr;
  gap: 8px 12px;
  font-size: 0.88rem;
}
.kv-key { color: var(--muted); }
@media (max-width: 640px) {
  .header-inner { padding: 10px 12px; }
  .container { padding: 14px 12px; }
  .poster-grid { grid-template-columns: repeat(auto-fill, minmax(144px, 1fr)); }
  .kv-list { grid-template-columns: 1fr; }
}
</style>
</head>
<body>
<header class="app-header">
  <div class="header-inner">
    <div class="brand">
      <div class="brand-mark" aria-hidden="true">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none">
          <path d="M12.6 2.5C13.4 6.2 10.2 8.1 9.5 10.6C8.8 13.1 10.9 14.9 12.1 14.9C13.6 14.9 14.7 13.4 14.4 11.4C16.9 13 18.2 15.6 17.5 18.2C16.8 20.7 14.5 22 11.8 22C8 22 5.4 19.2 5.8 15.1C6.2 11.3 9.7 8.4 12.6 2.5Z" fill="#FFF"/>
        </svg>
      </div>
      <div>
        <div class="brand-title">Fira Node</div>
        <div class="brand-sub">Flame Cinema Dashboard</div>
      </div>
    </div>
    <div class="header-controls">
      <div class="pill" id="healthPill">
        <span class="dot" id="healthDot"></span>
        <span id="healthText">Connecting...</span>
      </div>
      <div class="profile-bar" aria-label="Active profile">
        <span class="avatar-dot" id="activeAvatar">O</span>
        <select class="profile-select" id="profileSelect" aria-label="Switch active profile"></select>
        <button type="button" class="btn-ghost" id="openAddProfileBtn" title="Add Profile">+ Profile</button>
      </div>
      <button type="button" class="btn-primary" id="triggerScanBtn">Trigger Scan</button>
      <button type="button" class="btn-ghost" id="authBtn">Token</button>
    </div>
  </div>
  <nav class="nav-tabs" aria-label="Dashboard sections">
    <button type="button" class="tab-btn active" data-tab="library">Library Poster Wall</button>
    <button type="button" class="tab-btn" data-tab="health">Sources &amp; Health</button>
    <button type="button" class="tab-btn" data-tab="profiles">Profiles &amp; Transcoding</button>
  </nav>
</header>

<main class="container">
  <section id="tab-library" class="tab-panel active">
    <div id="continueSection" style="display:none">
      <div class="section-head">
        <h2 class="section-title">Continue Watching</h2>
        <span class="muted" id="continueProfileLabel"></span>
      </div>
      <div class="continue-grid" id="continueGrid"></div>
    </div>

    <div class="toolbar">
      <div class="search-box">
        <input type="search" id="searchInput" class="input" placeholder="Search titles, original names, pinyin..." autocomplete="off">
        <button type="button" id="searchClearBtn" class="btn-ghost">Clear</button>
      </div>
      <div class="chip-group" role="group" aria-label="Filter media kind">
        <button type="button" class="chip active" data-kind="">All</button>
        <button type="button" class="chip" data-kind="movie">Movies</button>
        <button type="button" class="chip" data-kind="series">Series</button>
      </div>
      <span class="muted" id="libraryCountLabel"></span>
    </div>

    <div class="poster-grid" id="posterGrid"></div>
  </section>

  <section id="tab-health" class="tab-panel">
    <div class="stats-grid" id="healthStatsGrid"></div>
    <div class="split-grid">
      <div class="card">
        <div class="section-head" style="margin-top:0">
          <h2 class="section-title">Media Sources</h2>
          <button type="button" class="btn-ghost" id="refreshHealthBtn">Refresh</button>
        </div>
        <div id="sourcesListContainer"></div>
      </div>
      <div class="card">
        <div class="section-head" style="margin-top:0">
          <h2 class="section-title">Library Health Diagnostics</h2>
        </div>
        <div id="healthIssuesContainer"></div>
      </div>
    </div>
  </section>

  <section id="tab-profiles" class="tab-panel">
    <div class="section-head" style="margin-top:0">
      <h2 class="section-title">Family Profiles &amp; Parental Controls</h2>
      <button type="button" class="btn-primary" id="profilesTabAddBtn">+ Add Profile</button>
    </div>
    <div class="profiles-grid" id="profilesGrid"></div>

    <div class="card">
      <div class="section-head" style="margin-top:0">
        <h2 class="section-title">FFmpeg &amp; Hardware Transcoding Status</h2>
      </div>
      <div class="kv-list" id="transcodeStatusList"></div>
    </div>
  </section>
</main>

<div class="modal-backdrop" id="playerModal" role="dialog" aria-modal="true" aria-labelledby="playerModalTitle">
  <div class="modal modal-wide">
    <div class="modal-head">
      <div>
        <h3 class="modal-title" id="playerModalTitle">Player</h3>
        <div class="muted" id="playerModalMeta" style="font-size:0.84rem"></div>
      </div>
      <button type="button" class="btn-ghost" id="closePlayerBtn">Close</button>
    </div>
    <div class="video-stage">
      <video id="videoPlayer" controls playsinline preload="metadata"></video>
    </div>
    <div class="form-row" style="justify-content:space-between;margin-bottom:10px">
      <div class="form-row">
        <label for="streamModeSelect" class="muted">Mode:</label>
        <select id="streamModeSelect" class="input" style="width:auto;padding:6px 10px">
          <option value="direct">Direct Stream</option>
          <option value="hls">HLS Transcode</option>
        </select>
        <select id="hlsQualitySelect" class="input" style="width:auto;padding:6px 10px">
          <option value="720p">720p</option>
          <option value="1080p">1080p</option>
          <option value="480p">480p</option>
          <option value="original">Original Remux</option>
        </select>
        <button type="button" class="btn-primary" id="reloadStreamBtn">Play Stream</button>
      </div>
      <span class="muted" id="playerStatusText" style="font-size:0.82rem"></span>
    </div>
    <p class="muted" id="playerOverview" style="margin:6px 0 0;font-size:0.88rem"></p>
  </div>
</div>

<div class="modal-backdrop" id="addProfileModal" role="dialog" aria-modal="true" aria-labelledby="addProfileTitle">
  <div class="modal">
    <div class="modal-head">
      <h3 class="modal-title" id="addProfileTitle">Add Family Profile</h3>
      <button type="button" class="btn-ghost" id="closeAddProfileBtn">Close</button>
    </div>
    <form id="addProfileForm">
      <div class="form-group">
        <label for="profileNameInput">Profile Name</label>
        <input id="profileNameInput" class="input" type="text" required maxlength="64" placeholder="e.g. Kids, Living Room, Alex">
      </div>
      <div class="form-group">
        <label>Avatar Color</label>
        <div class="swatch-row" id="colorSwatches"></div>
      </div>
      <div class="form-group">
        <label for="maxRatingSelect">Maximum Content Rating</label>
        <select id="maxRatingSelect" class="input">
          <option value="">Unlimited</option>
          <option value="G">G (All Ages)</option>
          <option value="PG">PG (Parental Guidance)</option>
          <option value="PG-13">PG-13 (Teens)</option>
          <option value="R">R (Mature)</option>
          <option value="TV-Y">TV-Y</option>
          <option value="TV-Y7">TV-Y7</option>
          <option value="TV-PG">TV-PG</option>
          <option value="TV-14">TV-14</option>
          <option value="TV-MA">TV-MA</option>
        </select>
      </div>
      <div class="form-group">
        <label class="form-row">
          <input id="isKidsCheckbox" type="checkbox">
          <span>Kids Mode (restricts mature genres &amp; enforces PG ceiling)</span>
        </label>
      </div>
      <div class="form-group">
        <label for="profilePinInput">Optional Access PIN (4-32 characters)</label>
        <input id="profilePinInput" class="input" type="password" minlength="4" maxlength="32" autocomplete="new-password" placeholder="Leave empty for no PIN">
      </div>
      <div class="form-row" style="justify-content:flex-end;margin-top:14px">
        <button type="button" class="btn-ghost" id="cancelAddProfileBtn">Cancel</button>
        <button type="submit" class="btn-primary">Create Profile</button>
      </div>
    </form>
  </div>
</div>

<div class="modal-backdrop" id="pinModal" role="dialog" aria-modal="true" aria-labelledby="pinModalTitle">
  <div class="modal">
    <div class="modal-head">
      <h3 class="modal-title" id="pinModalTitle">Enter Profile PIN</h3>
      <button type="button" class="btn-ghost" id="closePinBtn">Cancel</button>
    </div>
    <form id="pinForm">
      <div class="form-group">
        <label id="pinPromptLabel" for="pinVerifyInput">PIN required to switch profile</label>
        <input id="pinVerifyInput" class="input" type="password" required autocomplete="off" placeholder="Enter PIN">
      </div>
      <div class="muted" id="pinErrorText" style="color:var(--danger);font-size:0.84rem;min-height:20px"></div>
      <div class="form-row" style="justify-content:flex-end;margin-top:10px">
        <button type="submit" class="btn-primary">Unlock</button>
      </div>
    </form>
  </div>
</div>

<div class="modal-backdrop" id="authModal" role="dialog" aria-modal="true" aria-labelledby="authModalTitle">
  <div class="modal">
    <div class="modal-head">
      <h3 class="modal-title" id="authModalTitle">Bearer Token Authentication</h3>
      <button type="button" class="btn-ghost" id="closeAuthBtn">Close</button>
    </div>
    <form id="authForm">
      <div class="form-group">
        <label for="tokenInput">Server Bearer Token (stored only in this tab's sessionStorage)</label>
        <input id="tokenInput" class="input" type="password" autocomplete="off" placeholder="Enter FIRA_NODE_TOKEN">
      </div>
      <div class="muted" id="authErrorText" style="color:var(--danger);font-size:0.84rem;min-height:20px"></div>
      <div class="form-row" style="justify-content:space-between;margin-top:10px">
        <button type="button" class="btn-danger" id="clearTokenBtn">Clear Token</button>
        <button type="submit" class="btn-primary">Connect</button>
      </div>
    </form>
  </div>
</div>

<div class="toast" id="toast" role="status" aria-live="polite"></div>

<script>
(function () {
  "use strict";

  const TOKEN_KEY = "fira_node_token";
  const PROFILE_KEY = "fira_node_profile_id";
  const SWATCHES = ["#FF6B1A", "#E63946", "#2EC4B6", "#4EA8DE", "#9B5DE5", "#F4A261", "#2A9D8F"];
  const HEX_RE = /^#[0-9A-Fa-f]{6}$/;

  const state = {
    profiles: [],
    activeProfileId: null,
    pendingPinProfileId: null,
    selectedKind: "",
    searchQuery: "",
    selectedColor: SWATCHES[0],
    info: null,
    activeItem: null,
    activeTranscodeSessionId: null,
    activeHls: null,
    activeMseAbort: null,
    activeMseUrl: null,
    activeStreamMode: "direct",
    activeHlsStartSecs: 0,
    hlsJsLoadPromise: null,
    lastProgressSentAt: 0,
    searchTimer: null
  };

  function el(tag, props, children) {
    const node = document.createElement(tag);
    if (props) {
      if (props.className) node.className = props.className;
      if (props.text !== undefined && props.text !== null) node.textContent = String(props.text);
      if (props.type) node.type = props.type;
      if (props.value !== undefined) node.value = String(props.value);
      if (props.title) node.title = String(props.title);
      if (props.disabled) node.disabled = true;
      if (props.style) {
        for (const [k, v] of Object.entries(props.style)) {
          node.style[k] = v;
        }
      }
      if (props.onClick) node.addEventListener("click", props.onClick);
    }
    if (children) {
      for (const child of children) {
        if (child === null || child === undefined) continue;
        if (typeof child === "string") {
          node.appendChild(document.createTextNode(child));
        } else {
          node.appendChild(child);
        }
      }
    }
    return node;
  }

  function safeHex(color) {
    return typeof color === "string" && HEX_RE.test(color) ? color : "#FF6B1A";
  }

  function getToken() {
    try { return sessionStorage.getItem(TOKEN_KEY) || ""; } catch (_) { return ""; }
  }

  function setToken(val) {
    try {
      if (val) sessionStorage.setItem(TOKEN_KEY, val);
      else sessionStorage.removeItem(TOKEN_KEY);
    } catch (_) {}
  }

  function showToast(msg) {
    const t = document.getElementById("toast");
    t.textContent = String(msg);
    t.classList.add("show");
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => t.classList.remove("show"), 3600);
  }

  function formatDuration(ms) {
    if (!ms || ms <= 0) return "0:00";
    const totalSecs = Math.floor(ms / 1000);
    const hrs = Math.floor(totalSecs / 3600);
    const mins = Math.floor((totalSecs % 3600) / 60);
    const secs = totalSecs % 60;
    const pad = (n) => String(n).padStart(2, "0");
    return hrs > 0 ? hrs + ":" + pad(mins) + ":" + pad(secs) : mins + ":" + pad(secs);
  }

  function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return "0 B";
    const units = ["B", "KB", "MB", "GB", "TB"];
    let val = bytes;
    let i = 0;
    while (val >= 1024 && i < units.length - 1) {
      val /= 1024;
      i++;
    }
    return val.toFixed(i === 0 ? 0 : 1) + " " + units[i];
  }

  function formatUptime(secs) {
    if (!secs || secs < 60) return (secs || 0) + "s";
    const mins = Math.floor(secs / 60);
    if (mins < 60) return mins + "m";
    const hrs = Math.floor(mins / 60);
    if (hrs < 24) return hrs + "h " + (mins % 60) + "m";
    return Math.floor(hrs / 24) + "d " + (hrs % 24) + "h";
  }

  function openModal(id) {
    document.getElementById(id).classList.add("open");
  }

  function closeModal(id) {
    document.getElementById(id).classList.remove("open");
  }

  async function apiFetch(url, options) {
    const opts = Object.assign({ method: "GET" }, options || {});
    const headers = Object.assign({}, opts.headers || {});
    const token = getToken();
    if (token) headers["Authorization"] = "Bearer " + token;
    if (state.activeProfileId !== null) {
      headers["X-Fira-Profile"] = String(state.activeProfileId);
    }
    opts.headers = headers;
    const resp = await fetch(url, opts);
    if (resp.status === 401) {
      document.getElementById("authErrorText").textContent = token
        ? "Token rejected. Enter a valid Bearer token."
        : "Authentication is enabled on this server.";
      openModal("authModal");
      throw new Error("Unauthorized");
    }
    if (!resp.ok) {
      let msg = "HTTP " + resp.status;
      try {
        const errBody = await resp.json();
        if (errBody && errBody.message) msg = errBody.message;
      } catch (_) {}
      throw new Error(msg);
    }
    if (resp.status === 204) return null;
    return resp.json();
  }

  async function loadHealthz() {
    const dot = document.getElementById("healthDot");
    const txt = document.getElementById("healthText");
    try {
      const resp = await fetch("/healthz");
      if (!resp.ok) throw new Error("Unhealthy");
      const data = await resp.json();
      dot.className = "dot ok";
      txt.textContent = "v" + (data.version || "?") + " · up " + formatUptime(data.uptime_secs);
    } catch (_) {
      dot.className = "dot err";
      txt.textContent = "Offline";
    }
  }

  function activeProfile() {
    return state.profiles.find((p) => p.id === state.activeProfileId) || state.profiles[0] || null;
  }

  function renderProfileControls() {
    const select = document.getElementById("profileSelect");
    select.replaceChildren();
    for (const p of state.profiles) {
      let label = p.name;
      if (p.is_kids) label += " (Kids)";
      if (p.max_rating) label += " [" + p.max_rating + "]";
      if (p.has_pin) label += " [PIN]";
      const opt = el("option", { value: p.id, text: label });
      if (p.id === state.activeProfileId) opt.selected = true;
      select.appendChild(opt);
    }
    const cur = activeProfile();
    const avatar = document.getElementById("activeAvatar");
    if (cur) {
      avatar.style.background = safeHex(cur.avatar_color);
      avatar.textContent = (cur.name || "U").slice(0, 1).toUpperCase();
    }
    renderProfilesGrid();
  }

  async function loadProfiles() {
    const data = await apiFetch("/api/v1/profiles");
    state.profiles = Array.isArray(data.profiles) ? data.profiles : [];
    const savedRaw = (() => {
      try { return sessionStorage.getItem(PROFILE_KEY); } catch (_) { return null; }
    })();
    const savedId = savedRaw ? Number(savedRaw) : null;
    if (savedId && state.profiles.some((p) => p.id === savedId)) {
      state.activeProfileId = savedId;
    } else if (state.profiles.length > 0) {
      state.activeProfileId = state.profiles[0].id;
    } else {
      state.activeProfileId = null;
    }
    renderProfileControls();
  }

  async function selectProfileById(targetId) {
    const target = state.profiles.find((p) => p.id === targetId);
    if (!target) return;
    if (target.has_pin && target.id !== state.activeProfileId) {
      state.pendingPinProfileId = target.id;
      document.getElementById("pinPromptLabel").textContent = "Enter PIN for " + target.name;
      document.getElementById("pinVerifyInput").value = "";
      document.getElementById("pinErrorText").textContent = "";
      openModal("pinModal");
      renderProfileControls();
      return;
    }
    activateProfile(target.id);
  }

  function activateProfile(id) {
    state.activeProfileId = id;
    try { sessionStorage.setItem(PROFILE_KEY, String(id)); } catch (_) {}
    renderProfileControls();
    loadLibrary();
  }

  function makeMediaCard(item, isContinue) {
    const pct = item.duration_ms > 0
      ? Math.min(100, Math.round((item.position_ms / item.duration_ms) * 100))
      : 0;
    const badges = [];
    if (item.resolution_badge) badges.push(el("span", { className: "badge accent", text: item.resolution_badge }));
    if (item.hdr_badge) badges.push(el("span", { className: "badge warn", text: item.hdr_badge }));
    if (item.video_codec) badges.push(el("span", { className: "badge", text: item.video_codec.toUpperCase() }));
    if (item.is_watched) badges.push(el("span", { className: "badge ok", text: "Watched" }));

    const artChildren = [
      el("div", { className: "badge-row" }, badges),
      el("div", { className: "poster-monogram", text: (item.title || "?").slice(0, 2).toUpperCase() })
    ];
    if (pct > 0) {
      artChildren.push(
        el("div", { className: "progress-track" }, [
          el("div", { className: "progress-fill", style: { width: pct + "%" } })
        ])
      );
    }

    const leftMeta = [item.year ? String(item.year) : "", item.kind || ""].filter(Boolean).join(" · ");
    const rightMeta = isContinue
      ? formatDuration(item.position_ms) + " / " + formatDuration(item.duration_ms)
      : (item.rating ? "★ " + Number(item.rating).toFixed(1) : "");

    return el(
      "button",
      {
        type: "button",
        className: isContinue ? "poster-card continue-card" : "poster-card",
        onClick: () => openPlayerModal(item)
      },
      [
        el("div", { className: "poster-art" }, artChildren),
        el("div", { className: "poster-body" }, [
          el("div", { className: "poster-title", text: item.title, title: item.title }),
          el("div", { className: "poster-meta" }, [
            el("span", { text: leftMeta }),
            el("span", { text: rightMeta })
          ])
        ])
      ]
    );
  }

  async function loadLibrary() {
    const params = new URLSearchParams();
    params.set("limit", "60");
    if (state.selectedKind) params.set("kind", state.selectedKind);
    if (state.searchQuery) params.set("q", state.searchQuery);

    const [itemsData, continueData] = await Promise.all([
      apiFetch("/api/v1/library/items?" + params.toString()),
      apiFetch("/api/v1/library/continue?limit=12")
    ]);

    const cur = activeProfile();
    const cwItems = Array.isArray(continueData.items) ? continueData.items : [];
    const cwSection = document.getElementById("continueSection");
    const cwGrid = document.getElementById("continueGrid");
    cwGrid.replaceChildren();
    if (cwItems.length > 0) {
      cwSection.style.display = "block";
      document.getElementById("continueProfileLabel").textContent = cur ? "Profile: " + cur.name : "";
      for (const item of cwItems) {
        cwGrid.appendChild(makeMediaCard(item, true));
      }
    } else {
      cwSection.style.display = "none";
    }

    const items = Array.isArray(itemsData.items) ? itemsData.items : [];
    document.getElementById("libraryCountLabel").textContent = items.length + " item" + (items.length === 1 ? "" : "s");
    const grid = document.getElementById("posterGrid");
    grid.replaceChildren();
    if (items.length === 0) {
      grid.appendChild(el("div", {
        className: "empty-state",
        text: "No matching items in this profile's catalog. Click Trigger Scan to index media directories."
      }));
      return;
    }
    for (const item of items) {
      grid.appendChild(makeMediaCard(item, false));
    }
  }

  async function loadInfoAndHealth() {
    const [info, summary, health, sourcesData] = await Promise.all([
      apiFetch("/api/v1/info"),
      apiFetch("/api/v1/library/summary"),
      apiFetch("/api/v1/library/health?limit=100"),
      apiFetch("/api/v1/sources")
    ]);
    state.info = info;
    renderHealthTab(summary, health, sourcesData);
    renderTranscodeStatus(info);
  }

  function renderHealthTab(summary, health, sourcesData) {
    const statsGrid = document.getElementById("healthStatsGrid");
    statsGrid.replaceChildren();
    const hs = (health && health.summary) || {};
    const stats = [
      ["Total Items", hs.total_items || 0],
      ["Movies", summary.total_movies || 0],
      ["Series", summary.total_series || 0],
      ["Library Size", formatBytes(summary.total_library_bytes || 0)],
      ["Missing Files", hs.missing_file_count || 0],
      ["Unscraped", hs.unscraped_count || 0],
      ["Duplicate Groups", hs.duplicate_group_count || 0],
      ["Optical Discs", hs.optical_disc_count || 0]
    ];
    for (const [label, val] of stats) {
      statsGrid.appendChild(el("div", { className: "card" }, [
        el("div", { className: "stat-label", text: label }),
        el("div", { className: "stat-value", text: String(val) })
      ]));
    }

    const sourcesBox = document.getElementById("sourcesListContainer");
    sourcesBox.replaceChildren();
    const sources = (sourcesData && Array.isArray(sourcesData.sources)) ? sourcesData.sources : [];
    if (sources.length === 0) {
      sourcesBox.appendChild(el("div", { className: "empty-state", text: "No media sources configured." }));
    } else {
      const tbody = el("tbody");
      for (const s of sources) {
        const statusText = s.enabled ? "Enabled" : "Disabled";
        const errText = s.last_scan_error || "OK";
        tbody.appendChild(el("tr", null, [
          el("td", { text: s.name }),
          el("td", { text: s.kind }),
          el("td", { text: s.scan_mode }),
          el("td", { text: statusText }),
          el("td", { text: errText })
        ]));
      }
      sourcesBox.appendChild(el("table", { className: "list-table" }, [
        el("thead", null, [
          el("tr", null, [
            el("th", { text: "Name" }),
            el("th", { text: "Kind" }),
            el("th", { text: "Mode" }),
            el("th", { text: "State" }),
            el("th", { text: "Status" })
          ])
        ]),
        tbody
      ]));
    }

    const issuesBox = document.getElementById("healthIssuesContainer");
    issuesBox.replaceChildren();
    const missing = Array.isArray(health.missing_files) ? health.missing_files : [];
    const unscraped = Array.isArray(health.unscraped_items) ? health.unscraped_items : [];
    const dups = Array.isArray(health.duplicate_videos) ? health.duplicate_videos : [];
    if (missing.length === 0 && unscraped.length === 0 && dups.length === 0) {
      issuesBox.appendChild(el("div", { className: "empty-state", text: "All library health checks passed." }));
    } else {
      const tbody = el("tbody");
      for (const item of missing.slice(0, 20)) {
        tbody.appendChild(el("tr", null, [
          el("td", null, [el("span", { className: "badge warn", text: "Missing" })]),
          el("td", { text: item.title || item.path || "Unknown" })
        ]));
      }
      for (const item of unscraped.slice(0, 20)) {
        tbody.appendChild(el("tr", null, [
          el("td", null, [el("span", { className: "badge accent", text: "Unscraped" })]),
          el("td", { text: item.title || "Untitled" })
        ]));
      }
      for (const grp of dups.slice(0, 10)) {
        tbody.appendChild(el("tr", null, [
          el("td", null, [el("span", { className: "badge", text: "Duplicate" })]),
          el("td", { text: (grp.title || "Duplicate") + " (" + (grp.entries ? grp.entries.length : 0) + " files)" })
        ]));
      }
      issuesBox.appendChild(el("table", { className: "list-table" }, [
        el("thead", null, [
          el("tr", null, [
            el("th", { text: "Issue" }),
            el("th", { text: "Item" })
          ])
        ]),
        tbody
      ]));
    }
  }

  function renderProfilesGrid() {
    const grid = document.getElementById("profilesGrid");
    grid.replaceChildren();
    for (const p of state.profiles) {
      const isCurrent = p.id === state.activeProfileId;
      const isOwner = p.uid === "owner";
      const badges = [];
      if (isOwner) badges.push(el("span", { className: "badge accent", text: "Owner" }));
      if (p.is_kids) badges.push(el("span", { className: "badge ok", text: "Kids" }));
      badges.push(el("span", { className: "badge", text: p.max_rating ? "Max: " + p.max_rating : "Unlimited" }));
      if (p.has_pin) badges.push(el("span", { className: "badge warn", text: "PIN" }));

      const actions = [
        el("button", {
          type: "button",
          className: isCurrent ? "btn-primary" : "btn-ghost",
          text: isCurrent ? "Active" : "Switch",
          disabled: isCurrent,
          onClick: () => selectProfileById(p.id)
        })
      ];
      if (!isOwner) {
        actions.push(el("button", {
          type: "button",
          className: "btn-danger",
          text: "Delete",
          onClick: () => deleteProfile(p)
        }));
      }

      grid.appendChild(el("div", { className: isCurrent ? "profile-card current" : "profile-card" }, [
        el("div", { className: "profile-card-top" }, [
          el("div", {
            className: "avatar-lg",
            text: (p.name || "U").slice(0, 1).toUpperCase(),
            style: { background: safeHex(p.avatar_color) }
          }),
          el("div", null, [
            el("div", { text: p.name, style: { fontWeight: "700" } }),
            el("div", { className: "muted", text: "ID #" + p.id, style: { fontSize: "0.78rem" } })
          ])
        ]),
        el("div", { className: "badge-row" }, badges),
        el("div", { className: "card-actions" }, actions)
      ]));
    }
  }

  function renderTranscodeStatus(info) {
    const list = document.getElementById("transcodeStatusList");
    list.replaceChildren();
    if (!info) return;
    const hw = info.hwaccel || {};
    const rows = [
      ["FFmpeg Binary", hw.ffmpeg_available ? "Available" : "Unavailable (Direct Stream only)"],
      ["Configured HWAccel", hw.configured || "auto"],
      ["Active HWAccel", hw.active || "none"],
      ["Software Fallback", hw.software_encoder || "libx264"],
      ["Detected Encoders", Array.isArray(hw.detected_encoders) && hw.detected_encoders.length > 0 ? hw.detected_encoders.join(", ") : "None detected"],
      ["Active HLS Sessions", String(info.active_transcode_sessions || 0)],
      ["Active SyncPlay Rooms", String(info.active_syncplay_rooms || 0)],
      ["Sync Devices", String(info.sync_devices || 0)],
      ["Bearer Auth", info.auth_enabled ? "Enabled" : "Disabled"]
    ];
    for (const [k, v] of rows) {
      list.appendChild(el("div", { className: "kv-key", text: k }));
      list.appendChild(el("div", { text: v }));
    }
  }

  async function deleteProfile(profile) {
    try {
      await apiFetch("/api/v1/profiles/" + profile.id, { method: "DELETE" });
      showToast("Deleted profile " + profile.name);
      if (state.activeProfileId === profile.id) {
        state.activeProfileId = null;
      }
      await loadProfiles();
      await loadLibrary();
    } catch (err) {
      showToast("Failed to delete profile: " + err.message);
    }
  }

  function destroyClientHlsPipelines() {
    if (state.activeHls) {
      try { state.activeHls.destroy(); } catch (_) {}
      state.activeHls = null;
    }
    if (state.activeMseAbort) {
      try { state.activeMseAbort.abort(); } catch (_) {}
      state.activeMseAbort = null;
    }
    if (state.activeMseUrl) {
      try { URL.revokeObjectURL(state.activeMseUrl); } catch (_) {}
      state.activeMseUrl = null;
    }
  }

  function ensureHlsJs() {
    if (typeof window.Hls === "function") {
      return Promise.resolve(window.Hls);
    }
    if (state.hlsJsLoadPromise) {
      return state.hlsJsLoadPromise;
    }
    state.hlsJsLoadPromise = new Promise((resolve) => {
      const script = document.createElement("script");
      script.src = "/web/vendor/hls.min.js";
      script.async = true;
      script.onload = () => resolve(typeof window.Hls === "function" ? window.Hls : null);
      script.onerror = () => resolve(null);
      document.head.appendChild(script);
    });
    return state.hlsJsLoadPromise;
  }

  function resolveRelativeUrl(baseUrl, ref) {
    try {
      return new URL(ref, new URL(baseUrl, window.location.href)).pathname +
        new URL(ref, new URL(baseUrl, window.location.href)).search;
    } catch (_) {
      return ref;
    }
  }

  function parseM3u8Entries(text) {
    let initUri = null;
    const segments = [];
    let ended = false;
    for (const rawLine of text.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      if (line === "#EXT-X-ENDLIST") {
        ended = true;
      } else if (line.startsWith("#EXT-X-MAP:")) {
        const match = line.match(/URI="([^"]+)"/);
        if (match && match[1]) initUri = match[1];
      } else if (!line.startsWith("#")) {
        segments.push(line);
      }
    }
    return { initUri, segments, ended };
  }

  async function startMseFmp4Hls(video, masterUrl, statusEl) {
    const abort = new AbortController();
    state.activeMseAbort = abort;
    const mime = 'video/mp4; codecs="avc1.640028, mp4a.40.2"';
    const mediaSource = new MediaSource();
    const objUrl = URL.createObjectURL(mediaSource);
    state.activeMseUrl = objUrl;
    video.src = objUrl;

    const token = getToken();
    const fetchHeaders = token ? { "Authorization": "Bearer " + token } : {};

    const masterResp = await fetch(masterUrl, { headers: fetchHeaders, signal: abort.signal });
    if (!masterResp.ok) throw new Error("Master playlist HTTP " + masterResp.status);
    const masterText = await masterResp.text();
    const masterLines = masterText.split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.startsWith("#"));
    if (masterLines.length === 0) throw new Error("Empty HLS master playlist");
    const variantUrl = resolveRelativeUrl(masterUrl, masterLines[0]);

    await new Promise((resolve, reject) => {
      if (mediaSource.readyState === "open") { resolve(); return; }
      mediaSource.addEventListener("sourceopen", resolve, { once: true });
      abort.signal.addEventListener("abort", () => reject(new Error("aborted")), { once: true });
    });

    const sourceBuffer = mediaSource.addSourceBuffer(mime);
    const appendChunk = (buf) => new Promise((resolve, reject) => {
      if (abort.signal.aborted) { reject(new Error("aborted")); return; }
      const onEnd = () => {
        sourceBuffer.removeEventListener("error", onErr);
        resolve();
      };
      const onErr = () => {
        sourceBuffer.removeEventListener("updateend", onEnd);
        reject(new Error("MSE append failed"));
      };
      sourceBuffer.addEventListener("updateend", onEnd, { once: true });
      sourceBuffer.addEventListener("error", onErr, { once: true });
      sourceBuffer.appendBuffer(buf);
    });

    let initAppended = false;
    const seen = new Set();
    let startedPlay = false;

    const pollLoop = async () => {
      let emptyPolls = 0;
      while (!abort.signal.aborted) {
        const plResp = await fetch(variantUrl, { headers: fetchHeaders, signal: abort.signal });
        if (plResp.status === 404 && emptyPolls < 20) {
          emptyPolls++;
          await new Promise((r) => setTimeout(r, 300));
          continue;
        }
        if (!plResp.ok) throw new Error("Variant playlist HTTP " + plResp.status);
        const parsed = parseM3u8Entries(await plResp.text());
        if (parsed.initUri && !initAppended) {
          const initUrl = resolveRelativeUrl(variantUrl, parsed.initUri);
          const initResp = await fetch(initUrl, { headers: fetchHeaders, signal: abort.signal });
          if (!initResp.ok) throw new Error("Init segment HTTP " + initResp.status);
          await appendChunk(await initResp.arrayBuffer());
          initAppended = true;
        }
        let appendedAny = false;
        for (const seg of parsed.segments) {
          if (abort.signal.aborted) return;
          if (seen.has(seg)) continue;
          const segUrl = resolveRelativeUrl(variantUrl, seg);
          const segResp = await fetch(segUrl, { headers: fetchHeaders, signal: abort.signal });
          if (!segResp.ok) break;
          await appendChunk(await segResp.arrayBuffer());
          seen.add(seg);
          appendedAny = true;
          if (!startedPlay) {
            startedPlay = true;
            video.play().catch(() => {});
          }
        }
        if (parsed.ended) {
          if (mediaSource.readyState === "open" && !sourceBuffer.updating) {
            try { mediaSource.endOfStream(); } catch (_) {}
          }
          return;
        }
        await new Promise((r) => setTimeout(r, appendedAny ? 400 : 1000));
      }
    };

    pollLoop().catch((err) => {
      if (!abort.signal.aborted) {
        statusEl.textContent = "HLS playback error: " + err.message;
      }
    });
  }

  async function cleanupTranscodeSession() {
    destroyClientHlsPipelines();
    const sid = state.activeTranscodeSessionId;
    state.activeTranscodeSessionId = null;
    state.activeHlsStartSecs = 0;
    if (!sid) return;
    try {
      await apiFetch("/api/v1/transcode/" + encodeURIComponent(sid), { method: "DELETE" });
    } catch (_) {}
  }

  async function reportPlaybackProgress(force) {
    const item = state.activeItem;
    const profile = activeProfile();
    const video = document.getElementById("videoPlayer");
    if (!item || !profile || !video) return;
    const now = Date.now();
    if (!force && now - state.lastProgressSentAt < 10000) return;
    const offsetSecs = state.activeStreamMode === "hls" ? (state.activeHlsStartSecs || 0) : 0;
    const rawTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
    const posMs = Math.floor((rawTime + offsetSecs) * 1000);
    const itemDurMs = item.duration_ms || 0;
    const videoDurMs = Number.isFinite(video.duration) && video.duration > 0
      ? Math.floor((video.duration + offsetSecs) * 1000)
      : 0;
    const durMs = itemDurMs > 0 ? Math.max(itemDurMs, videoDurMs) : videoDurMs;
    if (posMs <= 0 && !force) return;
    state.lastProgressSentAt = now;
    try {
      await apiFetch("/api/v1/profiles/" + profile.id + "/progress", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          media_uid: item.uid,
          position_ms: posMs,
          duration_ms: durMs
        })
      });
    } catch (_) {}
  }

  async function startPlayerStream() {
    const item = state.activeItem;
    if (!item) return;
    await cleanupTranscodeSession();

    const video = document.getElementById("videoPlayer");
    const status = document.getElementById("playerStatusText");
    const mode = document.getElementById("streamModeSelect").value;
    const quality = document.getElementById("hlsQualitySelect").value;
    const token = getToken();
    const tokenSuffix = token ? "?token=" + encodeURIComponent(token) : "";
    state.activeStreamMode = mode;

    if (mode === "hls") {
      status.textContent = "Starting HLS session (" + quality + ")...";
      try {
        const startSecs = item.position_ms > 0 ? Math.floor(item.position_ms / 1000) : 0;
        const canNativeHls = Boolean(
          video.canPlayType("application/vnd.apple.mpegurl") ||
          video.canPlayType("application/x-mpegURL")
        );
        const HlsCtor = canNativeHls ? null : await ensureHlsJs();
        const canHlsJs = Boolean(HlsCtor && typeof HlsCtor.isSupported === "function" && HlsCtor.isSupported());
        const canMseFmp4 = !canNativeHls && !canHlsJs &&
          typeof MediaSource !== "undefined" &&
          typeof MediaSource.isTypeSupported === "function" &&
          MediaSource.isTypeSupported('video/mp4; codecs="avc1.640028, mp4a.40.2"');

        if (!canNativeHls && !canHlsJs && !canMseFmp4) {
          status.textContent = "Browser lacks HLS/MSE support; switch to Direct Stream.";
          return;
        }

        const session = await apiFetch("/api/v1/transcode/sessions", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            item_id: item.id,
            quality: quality,
            start_secs: startSecs > 0 ? startSecs : undefined,
            segment_format: canMseFmp4 ? "fmp4" : "ts"
          })
        });
        state.activeTranscodeSessionId = session.session_id;
        state.activeHlsStartSecs = startSecs;
        const masterUrl = "/api/v1/transcode/" + encodeURIComponent(session.session_id) + "/master.m3u8" + tokenSuffix;

        if (canHlsJs) {
          const hls = new HlsCtor({
            enableWorker: false,
            xhrSetup: (xhr) => {
              if (token) xhr.setRequestHeader("Authorization", "Bearer " + token);
            }
          });
          state.activeHls = hls;
          hls.loadSource(masterUrl);
          hls.attachMedia(video);
          hls.on(HlsCtor.Events.MANIFEST_PARSED, () => {
            video.play().catch(() => {});
          });
          hls.on(HlsCtor.Events.ERROR, (_ev, data) => {
            if (data && data.fatal) {
              status.textContent = "HLS error: " + (data.details || data.type || "fatal");
            }
          });
          status.textContent = "HLS.js session " + session.session_id.slice(0, 8) + " (" + quality + ")";
        } else if (canNativeHls) {
          video.src = masterUrl;
          status.textContent = "Native HLS session " + session.session_id.slice(0, 8) + " (" + quality + ")";
          video.play().catch(() => {});
        } else {
          status.textContent = "MSE fMP4 HLS session " + session.session_id.slice(0, 8) + " (" + quality + ")";
          await startMseFmp4Hls(video, masterUrl, status);
        }
      } catch (err) {
        status.textContent = "HLS unavailable: " + err.message;
      }
    } else {
      state.activeHlsStartSecs = 0;
      video.src = "/api/v1/items/" + item.id + "/stream" + tokenSuffix;
      status.textContent = "Direct stream ready";
      if (item.position_ms > 0) {
        video.addEventListener("loadedmetadata", function seekOnce() {
          video.removeEventListener("loadedmetadata", seekOnce);
          try { video.currentTime = item.position_ms / 1000; } catch (_) {}
        });
      }
      video.play().catch(() => {});
    }
  }

  function openPlayerModal(item) {
    state.activeItem = item;
    state.lastProgressSentAt = 0;
    document.getElementById("playerModalTitle").textContent = item.title || "Untitled";
    const metaParts = [item.year, item.kind, item.resolution_badge, item.hdr_badge, item.video_codec]
      .filter(Boolean);
    document.getElementById("playerModalMeta").textContent = metaParts.join(" · ");
    document.getElementById("playerOverview").textContent = item.overview || "No synopsis available.";
    openModal("playerModal");
    startPlayerStream();
  }

  async function closePlayerModal() {
    await reportPlaybackProgress(true);
    const video = document.getElementById("videoPlayer");
    video.pause();
    video.removeAttribute("src");
    video.load();
    await cleanupTranscodeSession();
    state.activeItem = null;
    closeModal("playerModal");
    loadLibrary().catch(() => {});
  }

  function renderColorSwatches() {
    const row = document.getElementById("colorSwatches");
    row.replaceChildren();
    for (const c of SWATCHES) {
      row.appendChild(el("button", {
        type: "button",
        className: c === state.selectedColor ? "swatch selected" : "swatch",
        title: c,
        style: { background: c },
        onClick: () => {
          state.selectedColor = c;
          renderColorSwatches();
        }
      }));
    }
  }

  async function refreshAll() {
    await loadHealthz();
    try {
      await loadProfiles();
      await Promise.all([loadLibrary(), loadInfoAndHealth()]);
    } catch (err) {
      if (err && err.message !== "Unauthorized") {
        showToast("Load error: " + err.message);
      }
    }
  }

  function wireEvents() {
    for (const btn of document.querySelectorAll(".tab-btn")) {
      btn.addEventListener("click", () => {
        const target = btn.getAttribute("data-tab");
        for (const b of document.querySelectorAll(".tab-btn")) {
          b.classList.toggle("active", b === btn);
        }
        for (const panel of document.querySelectorAll(".tab-panel")) {
          panel.classList.toggle("active", panel.id === "tab-" + target);
        }
        if (target === "health" || target === "profiles") {
          loadInfoAndHealth().catch(() => {});
        }
      });
    }

    for (const chip of document.querySelectorAll(".chip")) {
      chip.addEventListener("click", () => {
        state.selectedKind = chip.getAttribute("data-kind") || "";
        for (const c of document.querySelectorAll(".chip")) {
          c.classList.toggle("active", c === chip);
        }
        loadLibrary().catch(() => {});
      });
    }

    const searchInput = document.getElementById("searchInput");
    searchInput.addEventListener("input", () => {
      state.searchQuery = searchInput.value.trim();
      clearTimeout(state.searchTimer);
      state.searchTimer = setTimeout(() => loadLibrary().catch(() => {}), 220);
    });
    document.getElementById("searchClearBtn").addEventListener("click", () => {
      searchInput.value = "";
      state.searchQuery = "";
      loadLibrary().catch(() => {});
    });

    document.getElementById("profileSelect").addEventListener("change", (ev) => {
      const id = Number(ev.target.value);
      if (Number.isFinite(id)) selectProfileById(id);
    });

    const openAdd = () => {
      document.getElementById("addProfileForm").reset();
      state.selectedColor = SWATCHES[0];
      renderColorSwatches();
      openModal("addProfileModal");
    };
    document.getElementById("openAddProfileBtn").addEventListener("click", openAdd);
    document.getElementById("profilesTabAddBtn").addEventListener("click", openAdd);
    document.getElementById("closeAddProfileBtn").addEventListener("click", () => closeModal("addProfileModal"));
    document.getElementById("cancelAddProfileBtn").addEventListener("click", () => closeModal("addProfileModal"));

    document.getElementById("addProfileForm").addEventListener("submit", async (ev) => {
      ev.preventDefault();
      const name = document.getElementById("profileNameInput").value.trim();
      const maxRating = document.getElementById("maxRatingSelect").value;
      const isKids = document.getElementById("isKidsCheckbox").checked;
      const pin = document.getElementById("profilePinInput").value.trim();
      try {
        const created = await apiFetch("/api/v1/profiles", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            name: name,
            avatar_color: state.selectedColor,
            is_kids: isKids,
            max_rating: maxRating || null,
            pin: pin || null
          })
        });
        closeModal("addProfileModal");
        showToast("Created profile " + created.name);
        await loadProfiles();
      } catch (err) {
        showToast("Create profile failed: " + err.message);
      }
    });

    document.getElementById("closePinBtn").addEventListener("click", () => {
      state.pendingPinProfileId = null;
      closeModal("pinModal");
    });
    document.getElementById("pinForm").addEventListener("submit", async (ev) => {
      ev.preventDefault();
      const targetId = state.pendingPinProfileId;
      const pin = document.getElementById("pinVerifyInput").value;
      if (!targetId) return;
      try {
        const res = await apiFetch("/api/v1/profiles/" + targetId + "/verify-pin", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ pin: pin })
        });
        if (res && res.valid) {
          state.pendingPinProfileId = null;
          closeModal("pinModal");
          activateProfile(targetId);
        } else {
          document.getElementById("pinErrorText").textContent = "Incorrect PIN.";
        }
      } catch (err) {
        document.getElementById("pinErrorText").textContent = err.message;
      }
    });

    document.getElementById("triggerScanBtn").addEventListener("click", async () => {
      const btn = document.getElementById("triggerScanBtn");
      btn.disabled = true;
      btn.textContent = "Scanning...";
      try {
        const res = await apiFetch("/api/v1/scan", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ probe_headers: true })
        });
        showToast("Scan complete: +" + (res.added || 0) + " added, " + (res.updated || 0) + " updated");
        await Promise.all([loadLibrary(), loadInfoAndHealth()]);
      } catch (err) {
        showToast("Scan failed: " + err.message);
      } finally {
        btn.disabled = false;
        btn.textContent = "Trigger Scan";
      }
    });

    document.getElementById("refreshHealthBtn").addEventListener("click", () => {
      loadInfoAndHealth().catch(() => {});
    });

    document.getElementById("authBtn").addEventListener("click", () => {
      document.getElementById("tokenInput").value = getToken();
      document.getElementById("authErrorText").textContent = "";
      openModal("authModal");
    });
    document.getElementById("closeAuthBtn").addEventListener("click", () => closeModal("authModal"));
    document.getElementById("clearTokenBtn").addEventListener("click", () => {
      setToken("");
      document.getElementById("tokenInput").value = "";
      closeModal("authModal");
      showToast("Session token cleared");
      refreshAll();
    });
    document.getElementById("authForm").addEventListener("submit", (ev) => {
      ev.preventDefault();
      const val = document.getElementById("tokenInput").value.trim();
      setToken(val);
      closeModal("authModal");
      refreshAll();
    });

    document.getElementById("closePlayerBtn").addEventListener("click", () => {
      closePlayerModal();
    });
    document.getElementById("reloadStreamBtn").addEventListener("click", () => {
      startPlayerStream();
    });

    const video = document.getElementById("videoPlayer");
    video.addEventListener("timeupdate", () => reportPlaybackProgress(false));
    video.addEventListener("pause", () => reportPlaybackProgress(true));
    video.addEventListener("ended", () => reportPlaybackProgress(true));
  }

  wireEvents();
  renderColorSwatches();
  refreshAll();
  setInterval(loadHealthz, 30000);
})();
</script>
</body>
</html>
"##;

/// Serve the self-contained Flame Cinema Web Dashboard HTML with strict security headers.
pub async fn serve_web_dashboard() -> Response {
    let mut resp = Response::new(Body::from(DASHBOARD_HTML));
    *resp.status_mut() = StatusCode::OK;
    let headers = resp.headers_mut();
    headers.insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("text/html; charset=utf-8"),
    );
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    headers.insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    headers.insert(header::X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    headers.insert(
        header::REFERRER_POLICY,
        HeaderValue::from_static("no-referrer"),
    );
    headers.insert(
        HeaderName::from_static("content-security-policy"),
        HeaderValue::from_static(WEB_UI_CSP),
    );
    resp
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dashboard_html_is_zero_cdn_and_xss_safe() {
        assert!(DASHBOARD_HTML.contains("#0A080C"));
        assert!(DASHBOARD_HTML.contains("#FF6B1A"));
        assert!(DASHBOARD_HTML.contains("sessionStorage"));
        assert!(!DASHBOARD_HTML.contains("localStorage"));
        assert!(!DASHBOARD_HTML.contains("innerHTML"));
        assert!(!DASHBOARD_HTML.contains("outerHTML"));
        assert!(!DASHBOARD_HTML.contains("insertAdjacentHTML"));
        assert!(!DASHBOARD_HTML.contains("document.write"));
        assert!(!DASHBOARD_HTML.contains("https://"));
        assert!(!DASHBOARD_HTML.contains("http://"));
    }
}
