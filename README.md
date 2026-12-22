# BudgetTrip — Hyderabad · Arunachalam · Pondicherry

A responsive, single-file smart travel budget planner and itinerary calculator for the **Hyderabad → Arunachalam (Tiruvannamalai) → Pondicherry → Hyderabad** trip, created by **Bharath**.

## Features

- **Journey mood showcase** with animated editorial SVG illustrations for all three legs:
  - Spiritual sunrise (Hyderabad → Arunachalam)
  - Coastal getaway (Arunachalam → Pondicherry)
  - Sunset drive home (Pondicherry → Hyderabad)
- **English ↔ తెలుగు (Telugu) translator** right in the top bar (works offline, non-destructive toggle saved in `localStorage`)
- **Live budget overview & charts** with Chart.js (transport comparison, category breakdown, day-wise spend, per-person comparison, budget remaining)
- **Interactive route map** synced with leg distances and car route distance
- **Day-wise itinerary timeline** with auto-allocated/manual rounded cost inputs, reset-to-auto controls, and day reordering
- **Transport calculators** for Own Car, Sleeper Bus, and Train (with side-by-side comparison cards and lowest-cost badge)
- **Hotels, Food, Expense Manager, & Group Splitting** with editable traveller names and simplified minimum-transfer settlement plan
- **Exports:** CSV report, full Print / PDF, and itinerary-only printing
- **Optional Cloud Sync (Supabase):** Connect your own Supabase project for shared trips, invitations, live updates, and settlements — see [`SUPABASE_SETUP.md`](./SUPABASE_SETUP.md)

## Quick Start

1. Open `index.html` directly in your browser, **or** serve the folder locally:
   ```bash
   python -m http.server 8000
   ```
   and visit `http://localhost:8000`.
2. Deploy easily to **GitHub Pages** from repository **Settings → Pages → Deploy from branch (`main` / root)**.

## Security

No API keys, Supabase credentials, or OAuth secrets are committed to this repository. Cloud Sync accepts only a Supabase Project URL and publishable (`anon`) key at runtime.

---

Created by Bharath
