-- SalientConnect backend, part 1 of 2: tables, ledger, security rules.
-- Run in the Supabase SQL editor (as the default postgres role), then run 02_functions.sql.
-- All money is stored in kobo (1 naira = 100 kobo) as bigint.

-- Keep new objects private unless a later statement grants the exact access needed.
revoke create on schema public from public, anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;


create type user_role      as enum ('customer','business','artisan');
create type staff_role     as enum ('support','reviewer','finance','owner');
create type job_status     as enum ('open','accepted','inspect','quoted','progress','review','completed','declined','cancelled','disputed','resolved');
create type check_status   as enum ('pending','rec_approve','rec_reject','approved','rejected');
create type dispute_status as enum ('open','recommended','ruled','closed');

-- ---------- reference data ----------
create table lgas (name text primary key, state text not null, lat float8 not null, lng float8 not null);
insert into lgas(state,name,lat,lng) values
('Lagos','Agege',6.618,3.32),('Lagos','Ajeromi-Ifelodun',6.45,3.338),('Lagos','Alimosho',6.61,3.25),('Lagos','Amuwo-Odofin',6.465,3.29),
('Lagos','Apapa',6.448,3.359),('Lagos','Badagry',6.415,2.883),('Lagos','Epe',6.584,3.975),('Lagos','Eti-Osa',6.45,3.5),
('Lagos','Ibeju-Lekki',6.45,3.95),('Lagos','Ifako-Ijaiye',6.67,3.3),('Lagos','Ikeja',6.6018,3.3515),('Lagos','Ikorodu',6.619,3.5105),
('Lagos','Kosofe',6.59,3.39),('Lagos','Lagos Island',6.455,3.4),('Lagos','Lagos Mainland',6.5,3.38),('Lagos','Mushin',6.533,3.355),
('Lagos','Ojo',6.467,3.18),('Lagos','Oshodi-Isolo',6.55,3.33),('Lagos','Shomolu',6.537,3.385),('Lagos','Surulere',6.4969,3.3569),
('Ogun','Abeokuta North',7.2,3.32),('Ogun','Abeokuta South',7.1475,3.3619),('Ogun','Ado-Odo/Ota',6.68,3.23),('Ogun','Ewekoro',6.93,3.22),
('Ogun','Ifo',6.82,3.2),('Ogun','Ijebu East',6.8,4.1),('Ogun','Ijebu North',6.98,4.03),('Ogun','Ijebu North East',7.0,4.1),
('Ogun','Ijebu Ode',6.82,3.92),('Ogun','Ikenne',6.87,3.71),('Ogun','Imeko Afon',7.45,2.95),('Ogun','Ipokia',6.54,2.86),
('Ogun','Obafemi Owode',7.0,3.44),('Ogun','Odeda',7.23,3.52),('Ogun','Odogbolu',6.84,3.76),('Ogun','Ogun Waterside',6.58,4.35),
('Ogun','Remo North',6.98,3.68),('Ogun','Sagamu',6.84,3.65),('Ogun','Yewa North',7.24,3.02),('Ogun','Yewa South',6.89,3.02);

create table settings (
  key text primary key,
  value numeric not null check (value >= 0 and value = trunc(value)),
  note text,
  constraint settings_value_range check (
    (key in ('commission_bps','repeat_commission_bps','service_fee_bps','inspection_share_bps') and value <= 5000)
    or (key in ('escrow_bps','withdraw_now_bps') and value between 1 and 10000)
    or (key = 'reserve_days' and value between 1 and 3650)
    or (key in ('fee_base','fee_per_km','fee_min','fee_max','min_withdrawal') and value > 0 and value <= 1000000000000)
  ));
insert into settings(key,value,note) values
('commission_bps',1200,'Commission on labour, basis points (12%)'),
('repeat_commission_bps',800,'Commission on labour for repeat hires (8%)'),
('service_fee_bps',300,'Customer service fee on quotation total (3%)'),
('inspection_share_bps',1000,'Platform share of the inspection fee (10%)'),
('escrow_bps',7500,'Share of estimate or quotation held in escrow (75%)'),
('withdraw_now_bps',7500,'Share of artisan earnings withdrawable at once (75%)'),
('reserve_days',60,'Days before the reserve is released'),
('fee_base',150000,'Inspection fee base, kobo'),('fee_per_km',30000,'Inspection fee per km, kobo'),
('fee_min',150000,'Inspection fee minimum, kobo'),('fee_max',600000,'Inspection fee cap, kobo'),
('min_withdrawal',100000,'Minimum withdrawal, kobo');

-- ---------- people ----------
create table profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role user_role not null,
  full_name text not null,
  company_name text,
  state text, lga text references lgas(name),
  trades text[] not null default '{}',
  verified boolean not null default false,
  suspended boolean not null default false,
  created_at timestamptz not null default now());

-- Sensitive identity data lives apart so finance staff can never read it.
create table identity_private (
  user_id uuid primary key references profiles(id) on delete cascade,
  phone text, address text, nin_last4 text, cac_number text, rep_name text,
  bill_date date, photo_path text, bill_path text);

create table kyc_checks (
  user_id uuid not null references profiles(id) on delete cascade,
  kind text not null check (kind in ('nin','photo','bill','cac')),
  status check_status not null default 'pending',
  rec_by uuid, rec_note text, decided_by uuid, decision_note text,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind));

create table staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role staff_role not null, name text not null, active boolean not null default true);

-- ---------- work ----------
create table jobs (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references profiles(id),
  artisan_id uuid references profiles(id),
  direct_to uuid references profiles(id),
  repeat boolean not null default false,
  title text not null, description text, category text not null,
  state text, lga text not null references lgas(name),
  budget_est bigint not null check (budget_est > 0),
  deadline date not null,
  status job_status not null default 'open',
  inspection_fee bigint, labour bigint, parts bigint, parts_list text, days int, price bigint,
  decline_reason text,
  reserve_amount bigint not null default 0, reserve_release_at timestamptz, reserve_released boolean not null default false,
  completed_at timestamptz,
  created_at timestamptz not null default now());
create index on jobs(status, category);
create index on jobs(owner_id); create index on jobs(artisan_id);

create table reviews (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references jobs(id), reviewer_id uuid not null references profiles(id), reviewee_id uuid not null references profiles(id),
  stars int not null check (stars between 1 and 5), comment text, created_at timestamptz not null default now(),
  unique (job_id, reviewer_id));

create table messages (
  id bigint generated always as identity primary key,
  job_id uuid not null references jobs(id), sender_id uuid not null references profiles(id),
  body text not null check (length(body) <= 300), created_at timestamptz not null default now());

create table flags (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references jobs(id), user_id uuid references profiles(id),
  kind text not null, detail text,
  status text not null default 'open' check (status in ('open','recommended','dismissed','warned','suspended')),
  rec_by uuid, rec_action text, decided_by uuid, created_at timestamptz not null default now());

create table disputes (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references jobs(id), opened_by uuid not null references profiles(id), side text not null check (side in ('customer','artisan')),
  reason text not null, text text not null,
  status dispute_status not null default 'open', hot boolean not null default false,
  rec_outcome text, rec_pct int, rec_why text, rec_by uuid,
  ruling_outcome text, ruling_pct int, ruling_why text, ruling_by uuid, ruling_basis text,
  created_at timestamptz not null default now(), closed_at timestamptz);
create unique index one_open_dispute on disputes(job_id) where status <> 'closed';
create table dispute_notes (id bigint generated always as identity primary key, dispute_id uuid not null references disputes(id), author_id uuid not null, body text not null, created_at timestamptz not null default now());

-- ---------- money ----------
create table bank_accounts (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id),
  bank_name text not null, account_last4 text not null, account_name text not null,
  name_match boolean not null default false, paystack_recipient_code text, created_at timestamptz not null default now());
create table topups (id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), reference text not null unique, amount bigint not null check (amount > 0), created_at timestamptz not null default now());
create table withdrawals (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), bank_account_id uuid not null references bank_accounts(id),
  amount bigint not null check (amount > 0), status text not null default 'pending' check (status in ('pending','approved','paid','rejected','failed')),
  reason text, decided_by uuid, transfer_ref text, requested_at timestamptz not null default now(), decided_at timestamptz);
create unique index withdrawals_transfer_ref_unique on withdrawals(transfer_ref) where transfer_ref is not null;

-- Double-entry ledger. A balance is the sum of an account's entries.
-- 'external' is the outside world (negative = money received from Paystack and still in the system).
create table accounts (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('external','wallet','escrow','fee_hold','payable','reserve','withdrawal_hold','revenue')),
  owner_id uuid references profiles(id), job_id uuid references jobs(id), created_at timestamptz not null default now(),
  unique nulls not distinct (kind, owner_id, job_id));
create table journal (id bigint generated always as identity primary key, kind text not null, job_id uuid, memo text, actor uuid, created_at timestamptz not null default now());
create table ledger_entries (id bigint generated always as identity primary key, journal_id bigint not null references journal(id), account_id uuid not null references accounts(id), amount bigint not null check (amount <> 0));
create index on ledger_entries(account_id);

create function trg_append_only() returns trigger language plpgsql as $$ begin raise exception 'the ledger is append-only'; end $$;
create trigger journal_ro before update or delete on journal for each row execute function trg_append_only();
create trigger entries_ro before update or delete on ledger_entries for each row execute function trg_append_only();

-- A journal is posted as exactly two opposite entries by fn_move. Check at commit,
-- after both entries have been inserted, so a partial journal cannot persist.
create function trg_journal_balanced() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare entry_count bigint; net bigint;
begin
  select count(*), coalesce(sum(amount), 0) into entry_count, net from public.ledger_entries where journal_id = new.id;
  if entry_count <> 2 or net <> 0 then raise exception 'unbalanced_journal id=% count=% net=%', new.id, entry_count, net; end if;
  return null;
end $$;
create constraint trigger journal_balanced after insert on journal deferrable initially deferred
  for each row execute function trg_journal_balanced();

create table audit_log (id bigint generated always as identity primary key, at timestamptz not null default now(), actor_id uuid, actor_role text, action text not null, detail jsonb);

-- ---------- helpers used by security rules ----------
create function staff_role() returns staff_role language sql stable security definer set search_path = public, pg_temp as
$$ select role from staff where user_id = auth.uid() and active
  and auth.jwt()->>'aal' = 'aal2' $$;
create function reviews_revealed(p_job uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as
$$ select (select count(*) from reviews where job_id = p_job) = 2 $$;
create function job_under_review(p_job uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as
$$ select exists(select 1 from disputes where job_id = p_job) or exists(select 1 from flags where job_id = p_job) $$;

create function is_counterparty(p uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as
$$ select exists (select 1 from jobs j where (j.owner_id = auth.uid() and j.artisan_id = p) or (j.artisan_id = auth.uid() and j.owner_id = p)) $$;
create function can_see_open_job(cat text, direct uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as
$$ select exists (select 1 from profiles a where a.id = auth.uid() and a.role = 'artisan' and not a.suspended and cat = any (a.trades)) and (direct is null or direct = auth.uid()) $$;

create function trg_kyc_verified() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update profiles set verified = (select bool_and(status = 'approved') from kyc_checks where user_id = new.user_id) where id = new.user_id;
  return new;
end $$;
create trigger kyc_verified after insert or update on kyc_checks for each row execute function trg_kyc_verified();

-- ---------- row level security ----------
alter table lgas enable row level security; alter table settings enable row level security;
alter table profiles enable row level security; alter table identity_private enable row level security; alter table kyc_checks enable row level security;
alter table staff enable row level security; alter table jobs enable row level security; alter table reviews enable row level security;
alter table messages enable row level security; alter table flags enable row level security; alter table disputes enable row level security;
alter table dispute_notes enable row level security; alter table bank_accounts enable row level security; alter table topups enable row level security;
alter table withdrawals enable row level security; alter table accounts enable row level security; alter table journal enable row level security;
alter table ledger_entries enable row level security; alter table audit_log enable row level security;

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function staff_role(), reviews_revealed(uuid), job_under_review(uuid),
  is_counterparty(uuid), can_see_open_job(text, uuid) to authenticated;
grant select on lgas, settings, profiles, identity_private, kyc_checks, staff, jobs,
  reviews, messages, bank_accounts, topups, withdrawals, accounts, journal,
  ledger_entries, audit_log to authenticated;

create policy lgas_read     on lgas     for select to authenticated using (true);
create policy settings_read on settings for select to authenticated using (true);

create policy prof_self  on profiles for select to authenticated using (id = auth.uid());
create policy prof_party on profiles for select to authenticated using (is_counterparty(id));
create policy prof_staff on profiles for select to authenticated using (staff_role() is not null);

create policy idp_self  on identity_private for select to authenticated using (user_id = auth.uid());
create policy idp_staff on identity_private for select to authenticated using (staff_role() in ('support','reviewer','owner'));
create policy kyc_self  on kyc_checks for select to authenticated using (user_id = auth.uid());
create policy kyc_staff on kyc_checks for select to authenticated using (staff_role() in ('support','reviewer','owner'));

create policy staff_self  on staff for select to authenticated using (user_id = auth.uid() or staff_role() = 'owner');

create policy jobs_party on jobs for select to authenticated using (owner_id = auth.uid() or artisan_id = auth.uid());
create policy jobs_open  on jobs for select to authenticated using (status = 'open' and can_see_open_job(category, direct_to));

create policy rev_read on reviews for select to authenticated using (reviewer_id = auth.uid() or reviews_revealed(job_id));
create policy msg_party on messages for select to authenticated using (exists (select 1 from jobs j where j.id = messages.job_id and (j.owner_id = auth.uid() or j.artisan_id = auth.uid())));
create policy msg_staff on messages for select to authenticated using (staff_role() in ('support','reviewer','owner') and job_under_review(job_id));

create policy bank_self on bank_accounts for select to authenticated using (user_id = auth.uid());
create policy topup_self on topups for select to authenticated using (user_id = auth.uid());
create policy wd_self   on withdrawals for select to authenticated using (user_id = auth.uid());

create policy acct_read on accounts for select to authenticated using (owner_id = auth.uid()
  or exists (select 1 from jobs j where j.id = accounts.job_id and (j.owner_id = auth.uid() or j.artisan_id = auth.uid()))
  or staff_role() in ('finance','owner'));
create policy entry_read on ledger_entries for select to authenticated using (account_id in (select id from accounts));
create policy journal_read on journal for select to authenticated using (id in (select journal_id from ledger_entries));

create policy audit_read on audit_log for select to authenticated using (staff_role() = 'owner' or (actor_id = auth.uid() and staff_role() is not null));
-- flags, disputes, dispute_notes: no direct policies. People reach them only through the views and functions below.

-- ---------- role-limited views (these run with owner rights, so each one filters by staff role itself) ----------
create view public_artisans as
select p.id, p.full_name, p.trades, p.state, p.lga, p.verified,
  (select round(avg(r.stars), 1) from reviews r where r.reviewee_id = p.id and reviews_revealed(r.job_id)) as rating,
  (select count(*) from jobs j where j.artisan_id = p.id and j.status in ('completed','resolved')) as jobs_done
from profiles p where p.role = 'artisan' and not p.suspended;

create view v_my_disputes as
select d.id, d.job_id, d.status, d.reason, d.text, d.created_at,
  case when d.status = 'closed' then d.ruling_outcome end as outcome
from disputes d join jobs j on j.id = d.job_id where j.owner_id = auth.uid() or j.artisan_id = auth.uid();

create view v_staff_disputes as
select d.id, d.job_id, d.status, d.reason, d.text, d.side, d.hot, d.created_at, j.title, j.category,
  coalesce(c.company_name, c.full_name) as customer, a.full_name as artisan,
  case when staff_role() in ('reviewer','finance','owner') then j.labour end as labour,
  case when staff_role() in ('reviewer','finance','owner') then j.parts end as parts,
  case when staff_role() in ('reviewer','finance','owner') then (select coalesce(sum(e.amount),0) from ledger_entries e join accounts ac on ac.id = e.account_id where ac.kind = 'escrow' and ac.job_id = j.id) end as escrow,
  case when staff_role() in ('reviewer','finance','owner') then j.inspection_fee end as inspection_fee,
  d.rec_outcome, d.rec_pct, d.rec_why, (select full_name from profiles where id = d.rec_by) as rec_by,
  d.ruling_outcome, d.ruling_pct, d.ruling_why, (select full_name from profiles where id = d.ruling_by) as ruling_by, d.ruling_basis,
  (select coalesce(json_agg(json_build_object('by', (select full_name from profiles where id = n.author_id), 'body', n.body, 'at', n.created_at) order by n.id), '[]'::json) from dispute_notes n where n.dispute_id = d.id) as notes
from disputes d join jobs j on j.id = d.job_id join profiles c on c.id = j.owner_id left join profiles a on a.id = j.artisan_id
where case staff_role() when 'support' then d.status in ('open','recommended') when 'reviewer' then d.status in ('recommended','ruled','closed')
  when 'finance' then d.status in ('ruled','closed') when 'owner' then true else false end;

create view v_staff_kyc as
select k.user_id, k.kind, k.status, k.rec_note, k.decision_note, p.full_name, p.company_name, p.role,
  (select full_name from profiles where id = k.rec_by) as rec_by
from kyc_checks k join profiles p on p.id = k.user_id where staff_role() in ('support','reviewer','owner');

create view v_staff_flags as
select f.id, f.job_id, f.kind, f.detail, f.status, f.rec_action, (select full_name from profiles where id = f.rec_by) as rec_by, f.created_at
from flags f where case staff_role() when 'support' then f.status in ('open','recommended') when 'reviewer' then f.status in ('recommended','dismissed','warned','suspended')
  when 'owner' then true else false end;

create view v_staff_withdrawals as
select w.id, w.amount, w.status, w.requested_at, p.full_name, p.verified, b.bank_name, b.account_last4, b.account_name, b.name_match
from withdrawals w join profiles p on p.id = w.user_id join bank_accounts b on b.id = w.bank_account_id where staff_role() in ('finance','owner');

grant select on public_artisans, v_my_disputes, v_staff_disputes, v_staff_kyc, v_staff_flags, v_staff_withdrawals to authenticated;

-- ---------- private document storage (NIN photo, utility bill) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('kyc','kyc', false, 2097152, array['image/jpeg','image/png']) on conflict (id) do nothing;
create policy kyc_owner_read on storage.objects for select to authenticated
  using (bucket_id = 'kyc' and (storage.foldername(name))[1] = auth.uid()::text);
create policy kyc_owner_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'kyc' and (storage.foldername(name))[1] = auth.uid()::text
    and name in (auth.uid()::text || '/photo.jpg', auth.uid()::text || '/photo.png',
      auth.uid()::text || '/bill.jpg', auth.uid()::text || '/bill.png'));
create policy kyc_owner_replace on storage.objects for update to authenticated
  using (bucket_id = 'kyc' and (storage.foldername(name))[1] = auth.uid()::text
    and not exists (select 1 from kyc_checks k where k.user_id = auth.uid()
      and k.kind = case when name like '%/photo.%' then 'photo' else 'bill' end
      and k.status <> 'pending'))
  with check (bucket_id = 'kyc' and (storage.foldername(name))[1] = auth.uid()::text
    and name in (auth.uid()::text || '/photo.jpg', auth.uid()::text || '/photo.png',
      auth.uid()::text || '/bill.jpg', auth.uid()::text || '/bill.png'));
create policy kyc_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'kyc' and staff_role() in ('support','reviewer','owner'));
