# Britishce44 — Online Digital Platform

Full-stack online education platform for the First British Center for Online Education (Taiz, Yemen). Provides live virtual classrooms, AI-powered assessment and reporting, online quizzes with anti-cheat, teacher evaluation, attendance & results tracking, and a bilingual (Arabic/English) interface.

## Run & Operate

- `pnpm --filter @workspace/api-server run dev` — run the API server (port 5000)
- `pnpm run typecheck` — full typecheck across all packages
- `pnpm run build` — typecheck + build all packages
- `pnpm --filter @workspace/db run push` — push DB schema changes (dev only)
- Required env: `DATABASE_URL` — Postgres connection string

## Stack

- pnpm workspaces, Node.js 24, TypeScript 5.9
- API: Express 5 + Socket.IO
- DB: PostgreSQL + Drizzle ORM
- Real-time: mediasoup (WebRTC SFU) + Socket.IO
- Frontend: React 19 + Vite + Tailwind CSS v4
- Mobile: React Native (Expo)
- Desktop: Electron
- Validation: Zod, drizzle-zod
- AI: OpenAI GPT integration
- Integrations: Google Gmail/Drive/Calendar APIs

## Where things live

| Path | Contents |
|------|----------|
| `artifacts/api-server/` | Express API + Socket.IO + mediasoup |
| `artifacts/britishce44/` | Web SPA (React + Vite) |
| `artifacts/britishce44-mobile/` | Expo React Native mobile app |
| `artifacts/desktop/` | Electron desktop wrapper |
| `lib/db/` | Drizzle schema (source of truth for DB) |
| `lib/api-zod/` | Shared Zod validation schemas |
| `lib/api-client-react/` | Generated React Query hooks |
| `lib/api-spec/` | OpenAPI spec + Orval codegen |

## Architecture decisions

- **mediasoup for WebRTC SFU** with graceful fallback to P2P when not installed — enables scalable group video without per-participant mesh overhead
- **Dual report generation** (template fallback + AI via OpenAI) — AI failures never block report delivery
- **Bilingual first** — all UI text, reports, and notifications support Arabic (parents) and English (teachers)
- **Cron-driven assessment workflow** — daily scheduler reconciles sheets, runs reminders, generates milestones, syncs to Google Calendar
- **Flat rate-limiting via environment** — no external rate-limiter dependency; throttling is handled at the reverse-proxy level (Nginx)

## Product

- **Live Classrooms** — multi-participant video/audio with collaborative whiteboard, breakout rooms, polls, and recording
- **Student Assessment** — criteria-based scoring (1-5) with AI-generated bilingual reports emailed to parents and teachers
- **Teacher Evaluation** — configurable templates (column/weekly) with auto-generated evaluation reports
- **Online Quizzes** — full engine with AI anti-cheat, live teacher monitoring, and auto-grading
- **Attendance & Results** — spreadsheet-style tracking with color-coded statuses
- **Communications** — internal messenger, contact management, multi-channel messaging
- **Parent Portal** — view children's reports, attendance, and progress
- **PWA Student App** — mobile-installable student experience

## User preferences

- All dates are ISO `YYYY-MM-DD` (UTC) to avoid timezone issues
- Teaching week runs Sunday-Thursday (Yemen work week)
- Default language is Arabic; toggle to English in settings
- Access times can be restricted per user (e.g., teachers 07:00-22:00)

## Gotchas

- **Environment variables** are required at build time for the frontend (`VITE_SIGNALING_URL`, `VITE_ONLINE_MODE`)
- **Mediasoup** is optional and lazily loaded — install separately or run without for P2P-only classrooms
- **Google API** requires OAuth refresh token; without it, reports are generated but not emailed
- **OpenAI API key** is optional; without it, reports use template-based generation
- The `pnpm install` will skip optional dependencies (`mediasoup`, `electron`) by default

## Pointers

- DB schema source of truth: `lib/db/src/schema/`
- API routes: `artifacts/api-server/src/routes/`
- Frontend pages: `artifacts/britishce44/src/pages/`
- Deployment guides: `DEPLOY-FREE.md` (Hostinger + Render) and `DEPLOY-GUIDE.md` (VPS)
