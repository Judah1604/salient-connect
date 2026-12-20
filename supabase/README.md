# Supabase migrations for SalientConnect

The committed migration files are the deployable source of truth. They were adapted from
`backend/01_schema.sql` and `backend/02_functions.sql`, which remain reference copies.
Run migrations in timestamp order on a **new, empty development project**:

1. `20261220000100_initial_schema.sql` creates tables, RLS, views, grants, storage
   policies, constraints, and reference data.
2. `20261220000200_business_functions.sql` creates the ledger and RPC functions,
   validates privileged calls, and grants only intended function execution.

`backend/03_staff_template.sql` is deliberately **not** a migration. It needs real
Supabase Auth user IDs and must be reviewed and run manually after staff users have
been created and MFA has been enabled.

## Local checks

From the repository root:

```powershell
pnpm install
pnpm exec supabase config validate
pnpm --dir backend/tests install
pnpm --dir backend/tests test
pnpm build
```

The test harness runs the migration files against PGlite with Supabase Auth and
Storage stubs. Staff RPCs require an MFA-assured (`aal2`) session. A full local
Supabase stack also needs Docker:

```powershell
pnpm exec supabase start
pnpm exec supabase db reset
pnpm exec supabase stop
```

`db reset` without `--remote` targets only the local stack and erases its local
database. No seed file is enabled.

## Linking and applying to a development project

After the migration review is approved, obtain a **development-only** project
reference from the Supabase Dashboard. Then run:

```powershell
pnpm exec supabase login
pnpm exec supabase link --project-ref YOUR_DEV_PROJECT_REF
pnpm exec supabase migration list --remote
pnpm exec supabase db push --dry-run --remote
# Review the target and the exact pending migrations before proceeding.
pnpm exec supabase db push --remote
```

The final command changes the linked remote database. Do not run it without
explicit approval. Never run `db reset --remote` as a deployment shortcut. If the
development project already has SalientConnect objects, first reconcile its schema
and migration history; these initial `CREATE` migrations target an empty project.
The staff template is not included in `db push`.

## Client configuration and remaining integration work

Copy `.env.example` to `.env.local` and fill in the development project URL and
**publishable** key. `lib/supabase/client.js` exposes a browser client factory, but
neither UI calls it yet. The marketplace still uses browser demo data and the admin
page still uses a role picker. Do not mistake either for real authentication.

Never put a service-role/secret key, database password, Paystack key, or access token
in a `NEXT_PUBLIC_` variable or a committed file. `.env*` files and CLI state are
ignored by Git. These migrations do not implement Paystack initiation, signature
verification, or transfer reconciliation; live payments remain out of scope.
