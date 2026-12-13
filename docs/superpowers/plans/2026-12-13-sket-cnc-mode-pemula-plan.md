# Implementation Plan — Sket CNC Mode Pemula (3 Langkah) + Multi-Opsi Pisau & Ringkasan PT

> **For agentic workers:** Implementing in this session using TDD (RED → GREEN), CSP & UI-STANDARD checks, independent `opencode/hy4-flash-free` review, and safe SketchUp 2027 installation.

**Goal:** Menambahkan Mode Pemula 3 langkah pada UI Sket CNC dengan rekomendasi 2–3 opsi pisau aman setara aturan backend Rust, terjemahan peringatan awam, tombol saran aman terbatas, dan ringkasan koordinasi operator PT — sambil menjaga Mode Ahli 5 tab tetap utuh 100%.

**Architecture:** Logika murni terisolasi pada `beginner_assistant.js` (`window.SketBeginner`), terintegrasi lewat satu pengendali visibilitas `syncUiMode()` di `app.js` dan `<section id="beginner-workspace">` di `index.html`, serta penyempurnaan aman pada `cam_review.js` dan `style.css`.

**Tech Stack:** Vanilla ES6 JS (strict CSP), HTML5, CSS3, Playwright Chromium (`panel_smoke.py`), Python unittest (`test_packaging.py`), Ruby (`test_scanner.rb`).

**Spec:** `docs/superpowers/specs/2026-12-13-sket-cnc-mode-pemula-design.md`

---

## Global Constraints
- CSP ketat: nol inline `<script>`, nol inline event handler, nol atribut `style="..."`, nol `innerHTML` / `insertAdjacentHTML`.
- Hanya 1 `role="alert"` yang tampak sekaligus (`#scan-warning` ATAU `#notice` error).
- Nol perubahan file `.rb` dan `.rs`.
- Lulus viewport `1040x720` dan `420x520` tanpa horizontal overflow (`scrollWidth <= innerWidth`).

## Review Focus
1. Memilih bahan `Multipleks + HPL` (`plywood_hpl`) tidak pernah menyarankan `comp_6`/`comp_8`/`comp_6_lr` yang pasti gagal di backend `phase2_cam25d.rs`.
2. Klik kartu pisau cadangan Ø8 mm ketika `relief-dia` = 6 mm tidak mengubah `relief-dia` diam-diam dan wajib me-reset status siap ekspor G-code.
3. Tombol `Tandai saran aman` (`#review-safe-all`) pada campuran 5 error hanya mencentang `#review-tabs`, tidak menyentuh `slots`/`depths`/`skipSurface`/`flip`.
4. Pergantian pengendali mesin (`grbl` → `mach3`) langsung mengunci `#beg-save-gcode-btn` dan menandai ringkasan PT perlu hitung ulang (anti-stale).
5. Saat `runGenerateCam()` selesai di Mode Pemula, UI tetap di Langkah 3 bersama `#view-output`, tidak runtuh ke Mode Ahli 5 tab.

---

### Task 1: TDD RED — Tambahkan Skenario Mode Pemula di `panel_smoke.py`
**Files:**
- Modify: `plugins/sket-cnc/tests/panel_smoke.py`
- [x] Tambah helper `switch_to_expert_mode(page)` agar 6 skenario Mode Ahli eksisting tetap teruji penuh.
- [x] Tambah `exercise_beginner_mode(browser, output, width, height)` untuk `1040x720` dan `420x520` yang memverifikasi seluruh 5 Review Focus + CSP + responsif.
- [x] Jalankan `uv run --with playwright python plugins/sket-cnc/tests/panel_smoke.py` untuk memastikan Honest RED.

### Task 2: Logika Murni `beginner_assistant.js`
**Files:**
- Create: `plugins/sket-cnc/src/sket_cnc/ui/beginner_assistant.js`
- [x] Implementasikan `analyzeBoards`, `isValidCuttingTool`, `compressionHplEntry`, `checkToolEligibility`, `recommendTools`, `translateSafetyCheck`, `buildOperatorSummary`.
- [x] Verifikasi sintaks via `node --check`.

### Task 3: Pembaruan `cam_review.js`, `index.html`, `style.css`, dan `app.js`
**Files:**
- Modify: `plugins/sket-cnc/src/sket_cnc/ui/cam_review.js`
- Modify: `plugins/sket-cnc/src/sket_cnc/ui/index.html`
- Modify: `plugins/sket-cnc/src/sket_cnc/ui/style.css`
- Modify: `plugins/sket-cnc/src/sket_cnc/ui/app.js`
- [x] Hubungkan `<script src="beginner_assistant.js">`, tombol `#ui-mode-toggle-btn`, stepper 3 langkah, kartu opsi pisau, guard coakan sudut, tombol saran aman `#review-safe-all`, detail teknis `<details>`, dan kotak ringkasan PT.
- [x] Pastikan semua tombol baru masuk `BUSY_BUTTONS` dan `syncUiMode()` menjadi satu-satunya penulis visibilitas mode/panel.

### Task 4: Verifikasi Penuh, Screenshot Inspection, Tinjauan `hy4-flash-free` & Pasang ke SketchUp 2027
- [x] `node --check` ketiga file JS.
- [x] Jalankan `panel_smoke.py` (2×), `test_renderer.py`, `test_packaging.py`, `test_scanner.rb`, `ruff check`.
- [x] Periksa screenshot hasil render di `1040x720` dan `420x520`.
- [x] Minta review baca-saja ke subagent `opencode/hy4-flash-free`, perbaiki temuan valid, uji ulang.
- [x] Pasang ke SketchUp 2027 (`install_ecosystem.py`), muat ulang `sket_cnc`, jalankan `live_audit.py` (aman tanpa `--write-smoke`), lalu commit lokal di `fix/sket-cnc-audit-1000`.
