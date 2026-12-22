# BudgetTrip shared trips: Supabase setup

The planner remains usable as a local-only calculator. Shared accounts and trips need a Supabase project; project-specific credentials and Google OAuth credentials are intentionally not included in this repository.

## 1. Create the database

1. Create a Supabase project.
2. Open **SQL Editor**, paste and run [`supabase/schema.sql`](./supabase/schema.sql).
3. In **Project Settings → API**, copy the Project URL and the **publishable** key (or legacy `anon` key). Enter them in BudgetTrip's “Connect your Supabase project” panel.
4. Enter only the publishable/anon key. The browser refuses recognizable `service_role` JWTs and `sb_secret_` keys; never commit or publish privileged keys. Database access is guarded by RLS and server-side RPC functions.

The schema creates profiles, trips, memberships, hashed/expiring invite codes, shared expenses, split shares, payment records, server-side permission functions, RLS policies, and Realtime publication entries. Expense creation, invite redemption, member-role changes, removals, settlements, and trip deletion use permission-checking database functions.

Keep Supabase's Data API exposed-schema list limited to `public` and the normal GraphQL schema. Do not expose the internal `budgettrip_private` helper schema used by RLS policies.

## 2. Configure authentication

In **Authentication → URL Configuration**, set the deployed HTTPS origin as the Site URL and add it to the Redirect URLs allow-list. For local development, use a local HTTP server (not `file://`) and allow-list its exact origin, such as `http://localhost:8000/**`.

Email/password auth is built in. Configure email confirmation and SMTP in Supabase Auth if sign-ups should require verification.

For Google sign-in:

1. Create a Google OAuth client in Google Cloud Console.
2. Set its authorized redirect URI to the callback URL shown by Supabase under **Authentication → Providers → Google**.
3. Enable Google under Supabase **Authentication → Providers**, and enter the Google client ID and secret there. Keep the Google secret in Supabase, never in the frontend.

## 3. Run and use

Serve this folder from a static HTTPS host or a local HTTP server. A `file://` page cannot reliably complete OAuth redirects or be added as a Supabase redirect origin.

1. Connect the project URL and publishable/anon key in the app.
2. Sign up or log in (or use Google after enabling that provider).
3. Create a trip. The creator becomes its admin.
4. An admin creates an invite. Share its code/link; invite links expire after 7 days and allow up to 25 redemptions. Recipients sign in, then join with the code or link.
5. Members can add expenses and settle their own shares. Viewers can only read trip data. Admins can update trip settings, manage roles/members, issue invites, and delete the trip.

The URL invite parameter is `?join=<code>`. Realtime subscriptions update the shared planner, member list, expenses, shares, and payment history while the page is open.

## Security notes

- RLS is enabled on every exposed table. Trip membership and admin checks are evaluated by database policies and security-definer RPCs; hiding or disabling browser controls is only a usability measure.
- Invite codes are random, hashed at rest, role-scoped to `member` or `viewer`, expire, and have a use cap.
- Members cannot directly insert or edit database expense/payment rows. RPCs enforce participant membership, ownership, viewer restrictions, and payment status.
- The frontend stores only the Supabase URL and publishable/anon key in that browser's local storage. Do not treat the publishable key as authorization; RLS is the security boundary.
- Deploy only over HTTPS. Review your Supabase Auth, email, backup, and project-level rate-limit settings before inviting real users.
