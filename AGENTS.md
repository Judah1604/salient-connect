<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

<!-- BEGIN:nextjs-agent-upgrade -->

## Next.js upgrade reminders

Upgrade reminders emitted by this project's installed Next.js CLI during `next dev` or `next build` are part of the `experimental.agentUpgrade` workflow. Follow these reminders' instructions while respecting user instructions declining upgrades.

<!-- END:nextjs-agent-upgrade -->

## SalientConnect architecture

- The Next.js App Router has two JavaScript pages: `/` renders `components/Marketplace.js`, and `/admin` renders `components/Admin.js`. The original `SalientConnect.html` and `SalientConnect Admin.html` remain reference files. Keep their visual design, responsive layout, and user flows when changing the app.
- The current frontend is a **demo**. Marketplace state, including account details and uploaded images, is saved in browser `localStorage`; admin sign-in is a local role picker with sample data. Neither provides authentication or financial security. Never treat these values or UI checks as authorization.
- `supabase/migrations/` is the source of truth for deployable database changes. The supplied `backend/01_schema.sql` and `backend/02_functions.sql` remain reference copies; `backend/03_staff_template.sql` is a manual staff setup template requiring actual Auth user IDs. `backend/tests/` runs the migrations in PGlite. `supabase/README.md` documents the CLI workflow. The backend is not connected to the frontend.
- Supabase CLI is a pinned pnpm dev dependency. `lib/supabase/client.js` prepares a publishable-key browser client but is not called by either demo page. Public client values go in an ignored `.env.local` based on `.env.example`; privileged keys never enter client code.
- Do not deploy SQL, enable live payments, store real identity documents, or integrate Supabase until the audit blockers are fixed and separately reviewed. Keep secrets and service-role credentials out of browser code.

## Existing business rules to preserve

- Backend money amounts are integer **kobo**. The demo UI shows naira. Explicitly convert at the boundary; never mix units in a ledger function.
- A customer funds a wallet and posts a job with 75% of the estimated budget held in escrow. An artisan must be verified to accept jobs or request a withdrawal. Artisans see open jobs in their selected trades, with direct repeat-hire jobs limited to the designated artisan.
- The inspection fee is based on travel distance with a minimum and cap. The customer pays it before the artisan submits a quotation. A quote separates labour and parts. Platform commission applies to labour (12%, or 8% on a repeat hire); the customer service fee is 3%; the platform inspection-fee share is 10%. These are current settings, not permission to change rates during a security fix.
- After customer approval, 75% of artisan net earnings is immediately withdrawable and 25% is reserved for 60 days. The minimum withdrawal is ₦1,000. Withdrawal approval and transfer settlement are separate steps.
- A declined quotation refunds job escrow to the customer wallet; the inspection fee stays with the artisan less the platform share. A dispute freezes funds for support recommendation, reviewer ruling, and finance release. A split ruling sets the artisan share of held escrow. The dispute fee treatment and custody assumptions are identified in `backend/README.md` and must be confirmed before live operation.
- Both sides may review after completion; reviews are revealed after both have submitted. Chat blocks or masks contact details. Verification requires all applicable checks to be approved.
- Do not silently alter fees, refund destinations, reserve timing, staff duties, or customer and artisan permissions. Document a proposed rule change and obtain a business decision first.

## Security requirements for future work

- Every authorization check must reject `NULL` and unknown roles. For example, use `IS DISTINCT FROM` or an explicit positive allow-list rather than `NOT IN` alone. Check unauthenticated, ordinary authenticated, inactive staff, and each staff role in negative tests.
- Staff authorization also requires an MFA-assured (`aal2`) Supabase Auth session; creating a staff row alone is insufficient.
- Treat every `SECURITY DEFINER` RPC as a privileged API. Grant execution only to intended roles; revoke default `PUBLIC` access atomically with creation. Use a safe `search_path` with schema-qualified objects, including protection against temporary-object masking. Validate the caller, target row, input, and state transition inside the function. RLS does not protect rows read by an owner-privileged definer function.
- Use explicit table and view grants alongside RLS. Test the actual grant model, not a harness that grants every authenticated user table-wide `SELECT`. Check view outputs for role-specific columns and rows; owner-rights views need their own access filters.
- Identity documents must stay in a private bucket with least-privilege reads. An approved document must not be replaced or deleted without invalidating verification and starting a new review. Do not expose personal documents merely because their owner is an artisan. Never put full NIN, photos, bills, or service keys in logs or frontend demo storage when moving to production.
- Represent every money movement as a balanced, atomic journal. Enforce the journal invariant at the database boundary and prevent direct ledger writes. Lock the account or use an equivalent serialization mechanism before checking a **fresh** balance; test two concurrent debits against the same funds. Keep financial settings in valid ranges and verify related constraints together.
- Define permitted actions for suspended customers, artisans, and staff, including settlement of existing jobs and withdrawal of earned funds. Enforce the chosen rule consistently in RLS and RPCs, with tests.
- Authenticate payment callbacks before database calls. Verify event type, provider reference, amount, currency, intended user, and prior state. Record provider events and transfer references uniquely; make retries idempotent and conflicting replays visible for investigation. Reconcile external transfers with ledger entries before restoring a failed withdrawal.
- The current migrations and tests are a proposal, not production assurance. Run `pnpm --dir backend/tests test`, `pnpm exec supabase config validate`, and `pnpm build` after changes. Add concurrent transaction tests and a full local Supabase stack check before remote deployment. Never run `supabase db push --remote` without explicit approval. Keep frontend components in JavaScript and avoid new dependencies unless needed.
