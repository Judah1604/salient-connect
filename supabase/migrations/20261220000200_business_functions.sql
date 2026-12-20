-- SalientConnect backend, part 2 of 2: ledger, business rules and role-checked actions.
-- Run after 01_schema.sql. The app calls the rpc_* functions; Edge Functions call the fn_* ones with the service key.

-- ---------- settings, geography, fees ----------
create function s(k text) returns numeric language sql stable as $$ select value from settings where key = k $$;

create function fn_km(a1 float8, o1 float8, a2 float8, o2 float8) returns float8 language sql immutable as
$$ select 12742 * asin(sqrt(sin(radians(a2 - a1) / 2) ^ 2 + cos(radians(a1)) * cos(radians(a2)) * sin(radians(o2 - o1) / 2) ^ 2)) $$;

create function fn_inspection_fee(km float8) returns bigint language sql stable as
$$ select least(s('fee_max'), greatest(s('fee_min'), round(((s('fee_base') + s('fee_per_km') * km) / 10000.0)::numeric) * 10000))::bigint $$;

create function fn_split(p_labour bigint, p_parts bigint, p_fee bigint, p_repeat boolean)
returns table (price bigint, svc bigint, commission bigint, ins bigint, cust_total bigint, artisan_net bigint, platform bigint) language sql stable as $$
  with x as (select p_labour + p_parts as price,
    round((p_labour + p_parts) * s('service_fee_bps') / 10000.0)::bigint as svc,
    round(p_labour * (case when p_repeat then s('repeat_commission_bps') else s('commission_bps') end) / 10000.0)::bigint as com,
    round(p_fee * s('inspection_share_bps') / 10000.0)::bigint as ins)
  select price, svc, com, ins, price + svc, price - com - ins, com + ins + svc from x $$;

-- ---------- ledger primitives ----------
create function fn_bal(a uuid) returns bigint language sql volatile as $$ select coalesce(sum(amount), 0)::bigint from ledger_entries where account_id = a $$;

create function fn_acct(k text, o uuid default null, j uuid default null) returns uuid language plpgsql as $$
declare a uuid;
begin
  select id into a from accounts where kind = k and owner_id is not distinct from o and job_id is not distinct from j;
  if a is null then
    insert into accounts(kind, owner_id, job_id) values (k, o, j) on conflict do nothing;
    select id into a from accounts where kind = k and owner_id is not distinct from o and job_id is not distinct from j;
  end if;
  return a;
end $$;

create function fn_move(f uuid, t uuid, amt bigint, k text, j uuid default null, memo text default null) returns void language plpgsql as $$
declare jid bigint; fk text;
begin
  if amt = 0 then return; end if;
  if amt < 0 then raise exception 'bad_amount'; end if;
  select kind into fk from accounts where id = f;
  if fk <> 'external' then
    perform pg_advisory_xact_lock(hashtext(f::text));
    if fn_bal(f) < amt then raise exception 'insufficient_funds'; end if;
  end if;
  insert into journal(kind, job_id, memo, actor) values (k, j, memo, auth.uid()) returning id into jid;
  insert into ledger_entries(journal_id, account_id, amount) values (jid, f, -amt), (jid, t, amt);
end $$;

create function fn_audit(a text, d jsonb default null) returns void language sql as
$$ insert into audit_log(actor_id, actor_role, action, detail) values (auth.uid(), coalesce((select role::text from staff where user_id = auth.uid()), 'user'), a, d) $$;

-- Pays an artisan: 75% becomes withdrawable at once, 25% goes to the reserve until reserve_days have passed.
create function fn_pay_artisan(p_job uuid, p_artisan uuid, p_net bigint, p_src uuid) returns void language plpgsql as $$
declare imm bigint; res bigint;
begin
  if p_net <= 0 then return; end if;
  imm := floor(p_net * s('withdraw_now_bps') / 10000.0)::bigint; res := p_net - imm;
  perform fn_move(p_src, fn_acct('payable', p_artisan), imm, 'artisan_credit', p_job);
  if res > 0 then
    perform fn_move(p_src, fn_acct('reserve', p_artisan), res, 'artisan_reserve', p_job);
    update jobs set reserve_amount = reserve_amount + res, reserve_release_at = now() + make_interval(days => s('reserve_days')::int) where id = p_job;
  end if;
end $$;

-- ---------- called by Edge Functions (service role only) ----------
create function fn_credit_wallet(p_user uuid, p_amount bigint, p_ref text) returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
declare prior topups;
begin
  if p_user is null or p_amount is null or p_amount <= 0 or nullif(trim(p_ref), '') is null then raise exception 'bad_input'; end if;
  insert into topups(user_id, reference, amount) values (p_user, p_ref, p_amount) on conflict (reference) do nothing;
  if not found then
    select * into prior from topups where reference = p_ref;
    if prior.user_id is distinct from p_user or prior.amount is distinct from p_amount then raise exception 'conflicting_topup_reference'; end if;
    return false;                                        -- identical provider event retried
  end if;
  perform fn_move(fn_acct('external'), fn_acct('wallet', p_user), p_amount, 'topup', null, p_ref);
  return true;
end $$;

create function fn_name_key(x text) returns text language sql immutable as
$$ select string_agg(t, ' ' order by t) from unnest(string_to_array(lower(trim(regexp_replace(x, '[^A-Za-z ]', '', 'g'))), ' ')) t where t <> '' $$;

create function fn_add_bank_account(p_user uuid, p_bank text, p_last4 text, p_name text, p_recipient text) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare new_id uuid;
begin
  insert into bank_accounts(user_id, bank_name, account_last4, account_name, name_match, paystack_recipient_code)
  values (p_user, p_bank, p_last4, p_name, fn_name_key(p_name) = fn_name_key((select full_name from profiles where id = p_user)), p_recipient) returning bank_accounts.id into new_id;
  return new_id;
end $$;

create function fn_withdrawal_paid(p_id uuid, p_ref text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare w withdrawals;
begin
  if nullif(trim(p_ref), '') is null then raise exception 'bad_reference'; end if;
  select * into w from withdrawals where id = p_id for update;
  if w.status = 'paid' and w.transfer_ref = p_ref then return; end if;
  if w.id is null or w.status <> 'approved' then raise exception 'bad_state'; end if;
  perform fn_move(fn_acct('withdrawal_hold', w.user_id), fn_acct('external'), w.amount, 'payout', null, p_ref);
  update withdrawals set status = 'paid', transfer_ref = p_ref where id = p_id;
end $$;

create function fn_withdrawal_failed(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare w withdrawals;
begin
  select * into w from withdrawals where id = p_id for update;
  if w.status = 'failed' then return; end if;
  if w.id is null or w.status <> 'approved' then raise exception 'bad_state'; end if;
  perform fn_move(fn_acct('withdrawal_hold', w.user_id), fn_acct('payable', w.user_id), w.amount, 'payout_failed');
  update withdrawals set status = 'failed' where id = p_id;
end $$;

-- Schedule hourly (see README): select cron.schedule('release-reserves', '0 * * * *', 'select public.fn_release_reserves()');
create function fn_release_reserves() returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; n int := 0;
begin
  for j in select * from jobs where reserve_amount > 0 and not reserve_released and reserve_release_at <= now() for update loop
    perform fn_move(fn_acct('reserve', j.artisan_id), fn_acct('payable', j.artisan_id), j.reserve_amount, 'reserve_release', j.id);
    update jobs set reserve_released = true where id = j.id; n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- chat rules ----------
create function fn_num_blocked(t text) returns boolean language plpgsql immutable as $$
declare s text; k text[]; i int; w text[] := array['zero','oh','o','one','two','three','four','five','six','seven','eight','nine','ten','eleven','twelve','thirteen','fourteen','fifteen','sixteen','seventeen','eighteen','nineteen','twenty','thirty','forty','fifty','sixty','seventy','eighty','ninety','hundred','double','triple'];
begin
  s := lower(t);
  s := regexp_replace(s, '\mo[''’]?\s?clock\M', '', 'g');
  s := regexp_replace(s, '(\d),(?=\d{3}(?!\d))', '\1', 'g');
  s := regexp_replace(s, '\m(\d{1,3})\.(\d{1,2})\M(?!\.\d)', '\1\2', 'g');
  s := regexp_replace(s, '(\d):(?=\d{2}\M)', '\1', 'g');
  s := regexp_replace(s, '[^a-z0-9]+', ' ', 'g');
  k := regexp_split_to_array(trim(s), ' ');
  for i in 1 .. coalesce(array_length(k, 1), 0) loop
    if k[i] ~ '^[0-9o]{9,}$' and k[i] ~ '\d' then return true; end if;
    if i > 1 and (k[i] ~ '^\d+$' or k[i] = any (w)) and (k[i-1] ~ '^\d+$' or k[i-1] = any (w)) then return true; end if;
  end loop;
  return false;
end $$;

-- ---------- registration ----------
create function rpc_register(p_role user_role, p_name text, p_phone text, p_address text, p_lga text,
  p_nin_last4 text default null, p_bill_date date default null, p_trades text[] default '{}',
  p_company text default null, p_cac text default null, p_rep text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not_authenticated'; end if;
  if exists (select 1 from profiles where id = u) then raise exception 'already_registered'; end if;
  if coalesce(p_name, '') = '' or coalesce(p_address, '') = '' then raise exception 'missing_details'; end if;
  if p_lga is not null and not exists (select 1 from lgas where name = p_lga) then raise exception 'bad_location'; end if;
  if p_role = 'business' then
    if coalesce(p_company, '') = '' or coalesce(p_cac, '') = '' or coalesce(p_rep, '') = '' then raise exception 'missing_business_details'; end if;
  else
    if p_nin_last4 is null or p_nin_last4 !~ '^\d{4}$' then raise exception 'bad_nin'; end if;
    if p_bill_date is null or p_bill_date > current_date or p_bill_date < current_date - 92 then raise exception 'bill_not_recent'; end if;
  end if;
  if p_role = 'artisan' and (coalesce(array_length(p_trades, 1), 0) = 0 or p_lga is null) then raise exception 'trades_and_location_required'; end if;
  insert into profiles(id, role, full_name, company_name, state, lga, trades)
    values (u, p_role, p_name, p_company, (select state from lgas where name = p_lga), p_lga, case when p_role = 'artisan' then p_trades else '{}' end);
  insert into identity_private(user_id, phone, address, nin_last4, cac_number, rep_name, bill_date, photo_path, bill_path)
    values (u, p_phone, p_address, p_nin_last4, p_cac, p_rep, p_bill_date,
      case when p_role <> 'business' then u::text || '/photo.jpg' end, case when p_role <> 'business' then u::text || '/bill.jpg' end);
  insert into kyc_checks(user_id, kind) select u, k from unnest(case when p_role = 'business' then array['cac'] else array['nin','photo','bill'] end) k;
end $$;

-- ---------- job lifecycle ----------
create function rpc_post_job(p_title text, p_desc text, p_cat text, p_lga text, p_budget bigint, p_deadline date, p_direct uuid default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); pr profiles; need bigint; jid uuid; rep boolean := false;
begin
  select * into pr from profiles where id = u;
  if pr.id is null or pr.role = 'artisan' or pr.suspended then raise exception 'not_allowed'; end if;
  if p_budget <= 0 or p_deadline < current_date or coalesce(p_title, '') = '' or coalesce(p_cat, '') = '' then raise exception 'bad_input'; end if;
  if not exists (select 1 from lgas where name = p_lga) then raise exception 'bad_location'; end if;
  if p_direct is not null then
    if not exists (select 1 from jobs where owner_id = u and artisan_id = p_direct and status in ('completed','resolved')) then raise exception 'not_a_favourite'; end if;
    rep := true;
  end if;
  need := ceil(p_budget * s('escrow_bps') / 10000.0)::bigint;
  insert into jobs(owner_id, title, description, category, state, lga, budget_est, deadline, direct_to, repeat)
    values (u, p_title, p_desc, p_cat, (select state from lgas where name = p_lga), p_lga, p_budget, p_deadline, p_direct, rep) returning id into jid;
  perform fn_move(fn_acct('wallet', u), fn_acct('escrow', null, jid), need, 'escrow_lock', jid);
  return jid;
end $$;

create function rpc_accept_job(p_job uuid) returns bigint language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); a profiles; j jobs; la lgas; lj lgas; fee bigint;
begin
  select * into a from profiles where id = u;
  if a.id is null or a.role <> 'artisan' or a.suspended then raise exception 'not_allowed'; end if;
  if not a.verified then raise exception 'not_verified'; end if;
  select * into j from jobs where id = p_job for update;
  if j.id is null or j.status <> 'open' then raise exception 'not_open'; end if;
  if not (j.category = any (a.trades)) then raise exception 'wrong_trade'; end if;
  if j.direct_to is not null and j.direct_to <> u then raise exception 'private_job'; end if;
  select * into la from lgas where name = a.lga; select * into lj from lgas where name = j.lga;
  fee := fn_inspection_fee(fn_km(la.lat, la.lng, lj.lat, lj.lng));
  update jobs set artisan_id = u, status = 'accepted', inspection_fee = fee where id = p_job;
  return fee;
end $$;

create function rpc_pay_inspection_fee(p_job uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs;
begin
  select * into j from jobs where id = p_job for update;
  if j.owner_id <> auth.uid() or j.status <> 'accepted' then raise exception 'not_allowed'; end if;
  perform fn_move(fn_acct('wallet', j.owner_id), fn_acct('fee_hold', null, j.id), j.inspection_fee, 'inspection_fee', j.id);
  update jobs set status = 'inspect' where id = j.id;
end $$;

create function rpc_submit_quote(p_job uuid, p_labour bigint, p_parts bigint, p_list text, p_days int) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs;
begin
  select * into j from jobs where id = p_job for update;
  if j.artisan_id <> auth.uid() or j.status <> 'inspect' then raise exception 'not_allowed'; end if;
  if p_labour is null or p_labour <= 0 or p_parts is null or p_parts < 0 or (p_parts > 0 and coalesce(p_list, '') = '') then raise exception 'bad_input'; end if;
  update jobs set labour = p_labour, parts = p_parts, parts_list = p_list, days = greatest(coalesce(p_days, 1), 1), price = p_labour + p_parts, status = 'quoted' where id = p_job;
end $$;

create function rpc_approve_quote(p_job uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; esc uuid; gap bigint;
begin
  select * into j from jobs where id = p_job for update;
  if j.owner_id <> auth.uid() or j.status <> 'quoted' then raise exception 'not_allowed'; end if;
  esc := fn_acct('escrow', null, j.id);
  gap := ceil(j.price * s('escrow_bps') / 10000.0)::bigint - fn_bal(esc);
  if gap > 0 then perform fn_move(fn_acct('wallet', j.owner_id), esc, gap, 'escrow_topup', j.id); end if;
  update jobs set status = 'progress' where id = j.id;
end $$;

create function rpc_mark_done(p_job uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update jobs set status = 'review' where id = p_job and artisan_id = auth.uid() and status = 'progress';
  if not found then raise exception 'not_allowed'; end if;
end $$;

create function rpc_release_payment(p_job uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; sp record; esc uuid; fee uuid; due bigint; w uuid;
begin
  select * into j from jobs where id = p_job for update;
  if j.owner_id <> auth.uid() or j.status <> 'review' then raise exception 'not_allowed'; end if;
  select * into sp from fn_split(j.labour, j.parts, j.inspection_fee, j.repeat);
  esc := fn_acct('escrow', null, j.id); fee := fn_acct('fee_hold', null, j.id); w := fn_acct('wallet', j.owner_id);
  due := sp.cust_total - fn_bal(esc) - fn_bal(fee);
  if due > 0 then perform fn_move(w, esc, due, 'balance_due', j.id);
  elsif due < 0 then perform fn_move(esc, w, -due, 'escrow_excess_refund', j.id); end if;
  perform fn_move(fee, esc, fn_bal(fee), 'fee_credited', j.id);
  perform fn_move(esc, fn_acct('revenue'), sp.platform, 'platform_revenue', j.id);
  perform fn_pay_artisan(j.id, j.artisan_id, sp.artisan_net, esc);
  update jobs set status = 'completed', completed_at = now() where id = j.id;
end $$;

create function rpc_decline_quote(p_job uuid, p_reason text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; esc uuid; fee uuid; fb bigint; ins bigint;
begin
  select * into j from jobs where id = p_job for update;
  if j.owner_id <> auth.uid() or j.status <> 'quoted' then raise exception 'not_allowed'; end if;
  if coalesce(p_reason, '') = '' then raise exception 'reason_required'; end if;
  esc := fn_acct('escrow', null, j.id); fee := fn_acct('fee_hold', null, j.id);
  perform fn_move(esc, fn_acct('wallet', j.owner_id), fn_bal(esc), 'escrow_refund', j.id);
  fb := fn_bal(fee); ins := round(fb * s('inspection_share_bps') / 10000.0)::bigint;
  perform fn_move(fee, fn_acct('revenue'), ins, 'platform_revenue', j.id);
  perform fn_pay_artisan(j.id, j.artisan_id, fb - ins, fee);
  update jobs set status = 'declined', decline_reason = p_reason where id = j.id;
  if p_reason = 'Found another artisan' then insert into flags(job_id, user_id, kind, detail) values (j.id, j.artisan_id, 'declined_found_another', p_reason); end if;
end $$;

create function rpc_cancel_job(p_job uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; esc uuid;
begin
  select * into j from jobs where id = p_job for update;
  if j.owner_id <> auth.uid() or j.status not in ('open','accepted') then raise exception 'not_allowed'; end if;
  esc := fn_acct('escrow', null, j.id);
  perform fn_move(esc, fn_acct('wallet', j.owner_id), fn_bal(esc), 'escrow_refund', j.id);
  update jobs set status = 'cancelled' where id = j.id;
end $$;

create function rpc_submit_review(p_job uuid, p_stars int, p_comment text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; u uuid := auth.uid();
begin
  select * into j from jobs where id = p_job;
  if j.status not in ('completed','resolved') or (u is distinct from j.owner_id and u is distinct from j.artisan_id) then raise exception 'not_allowed'; end if;
  insert into reviews(job_id, reviewer_id, reviewee_id, stars, comment) values (p_job, u, case when u = j.owner_id then j.artisan_id else j.owner_id end, p_stars, p_comment);
end $$;

create function rpc_send_message(p_job uuid, p_body text) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; u uuid := auth.uid(); masked text;
begin
  select * into j from jobs where id = p_job;
  if (u is distinct from j.owner_id and u is distinct from j.artisan_id) or j.status not in ('inspect','quoted','progress','review','disputed') then raise exception 'not_allowed'; end if;
  if coalesce(trim(p_body), '') = '' then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;
  if fn_num_blocked(p_body) then
    insert into flags(job_id, user_id, kind, detail) values (p_job, u, 'blocked_phone', null);
    return jsonb_build_object('ok', false, 'reason', 'blocked');
  end if;
  masked := regexp_replace(p_body, '\S+@\S+\.\S+', '[email hidden]', 'g');
  if masked <> p_body or p_body ~* '(whats?app|call me|my number|pay me directly|outside the app|off the app)' then
    insert into flags(job_id, user_id, kind, detail) values (p_job, u, 'contact_share_attempt', null);
  end if;
  insert into messages(job_id, sender_id, body) values (p_job, u, masked);
  return jsonb_build_object('ok', true);
end $$;

-- ---------- disputes ----------
create function rpc_open_dispute(p_job uuid, p_reason text, p_text text) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare j jobs; u uuid := auth.uid(); new_id uuid;
begin
  select * into j from jobs where id = p_job for update;
  if (u is distinct from j.owner_id and u is distinct from j.artisan_id) or j.status not in ('inspect','quoted','progress','review') then raise exception 'not_allowed'; end if;
  if length(coalesce(p_text, '')) < 10 then raise exception 'describe_the_issue'; end if;
  insert into disputes(job_id, opened_by, side, reason, text) values (p_job, u, case when u = j.owner_id then 'customer' else 'artisan' end, p_reason, p_text) returning disputes.id into new_id;
  update jobs set status = 'disputed' where id = p_job;
  return new_id;
end $$;

create function rpc_dispute_note(p_id uuid, p_body text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is null then raise exception 'not_allowed'; end if;
  insert into dispute_notes(dispute_id, author_id, body) values (p_id, auth.uid(), p_body);
end $$;

create function rpc_dispute_escalate(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is null then raise exception 'not_allowed'; end if;
  update disputes set hot = not hot where id = p_id;
end $$;

create function rpc_dispute_recommend(p_id uuid, p_outcome text, p_pct int, p_why text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is null or staff_role() not in ('support','owner') then raise exception 'not_allowed'; end if;
  if p_outcome is null or p_outcome not in ('release','refund','split') or length(coalesce(p_why, '')) < 10
    or (p_outcome = 'split' and (p_pct is null or p_pct not between 0 and 100)) then raise exception 'bad_input'; end if;
  update disputes set status = 'recommended', rec_outcome = p_outcome, rec_pct = case when p_outcome = 'split' then p_pct end, rec_why = p_why, rec_by = auth.uid() where id = p_id and status = 'open';
  if not found then raise exception 'bad_state'; end if;
  perform fn_audit('dispute_recommended', jsonb_build_object('dispute', p_id, 'outcome', p_outcome));
end $$;

create function rpc_dispute_rule(p_id uuid, p_outcome text, p_pct int, p_why text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare d disputes; basis text;
begin
  if staff_role() is null or staff_role() not in ('reviewer','owner') then raise exception 'not_allowed'; end if;
  select * into d from disputes where id = p_id for update;
  if d.id is null or (d.status <> 'recommended' and not (d.status = 'open' and staff_role() = 'owner')) then raise exception 'bad_state'; end if;
  if p_outcome is null or p_outcome not in ('release','refund','split') or length(coalesce(p_why, '')) < 10 or (p_outcome = 'split' and (p_pct is null or p_pct not between 0 and 100)) then raise exception 'bad_input'; end if;
  basis := case when d.rec_outcome is null then 'ruled directly'
    when d.rec_outcome = p_outcome and coalesce(d.rec_pct, 0) = coalesce(case when p_outcome = 'split' then p_pct end, 0) then 'approved the first reviewer''s recommendation'
    else 'overrode the first reviewer''s recommendation' end;
  update disputes set status = 'ruled', ruling_outcome = p_outcome, ruling_pct = case when p_outcome = 'split' then p_pct end, ruling_why = p_why, ruling_by = auth.uid(), ruling_basis = basis where id = p_id;
  perform fn_audit('dispute_ruled', jsonb_build_object('dispute', p_id, 'outcome', p_outcome, 'basis', basis));
end $$;

create function rpc_dispute_return(p_id uuid, p_why text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare d disputes; r staff_role := staff_role();
begin
  if length(coalesce(p_why, '')) < 10 then raise exception 'bad_input'; end if;
  select * into d from disputes where id = p_id for update;
  if r in ('reviewer','owner') and d.status = 'recommended' then update disputes set status = 'open' where id = p_id;
  elsif r in ('finance','owner') and d.status = 'ruled' then update disputes set status = 'recommended' where id = p_id;
  else raise exception 'not_allowed'; end if;
  insert into dispute_notes(dispute_id, author_id, body) values (p_id, auth.uid(), r::text || ' returned the case: ' || p_why);
  perform fn_audit('dispute_returned', jsonb_build_object('dispute', p_id));
end $$;

create function rpc_dispute_pay(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare d disputes; j jobs; esc uuid; fee uuid; e bigint; fb bigint; sh bigint; com bigint; ins bigint;
begin
  if staff_role() is null or staff_role() not in ('finance','owner') then raise exception 'not_allowed'; end if;
  select * into d from disputes where id = p_id for update;
  if d.id is null or d.status <> 'ruled' then raise exception 'bad_state'; end if;
  select * into j from jobs where id = d.job_id for update;
  esc := fn_acct('escrow', null, j.id); fee := fn_acct('fee_hold', null, j.id); e := fn_bal(esc); fb := fn_bal(fee);
  sh := case d.ruling_outcome when 'release' then e when 'refund' then 0 else round(e * coalesce(d.ruling_pct, 0) / 100.0)::bigint end;
  com := round(sh * (case when j.repeat then s('repeat_commission_bps') else s('commission_bps') end) / 10000.0)::bigint;
  perform fn_move(esc, fn_acct('wallet', j.owner_id), e - sh, 'dispute_refund', j.id);
  perform fn_move(esc, fn_acct('revenue'), com, 'platform_revenue', j.id);
  perform fn_pay_artisan(j.id, j.artisan_id, sh - com, esc);
  ins := round(fb * s('inspection_share_bps') / 10000.0)::bigint;     -- the inspection fee stays with the artisan, less the platform share
  perform fn_move(fee, fn_acct('revenue'), ins, 'platform_revenue', j.id);
  perform fn_pay_artisan(j.id, j.artisan_id, fb - ins, fee);
  update disputes set status = 'closed', closed_at = now() where id = p_id;
  update jobs set status = 'resolved', completed_at = now() where id = j.id;
  perform fn_audit('dispute_paid', jsonb_build_object('dispute', p_id, 'awarded', sh, 'commission', com, 'refunded', e - sh));
end $$;

-- ---------- identity checks and flags (two stages) ----------
create function rpc_kyc_recommend(p_user uuid, p_kind text, p_approve boolean, p_note text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is null or staff_role() not in ('support','owner') then raise exception 'not_allowed'; end if;
  if p_approve is null then raise exception 'bad_input'; end if;
  update kyc_checks set status = case when p_approve then 'rec_approve' else 'rec_reject' end::check_status, rec_by = auth.uid(), rec_note = p_note, updated_at = now()
    where user_id = p_user and kind = p_kind and status = 'pending';
  if not found then raise exception 'bad_state'; end if;
  perform fn_audit('kyc_recommended', jsonb_build_object('user', p_user, 'kind', p_kind, 'approve', p_approve));
end $$;

create function rpc_kyc_decide(p_user uuid, p_kind text, p_approve boolean, p_note text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare r staff_role := staff_role();
begin
  if r is null or r not in ('reviewer','owner') then raise exception 'not_allowed'; end if;
  if p_approve is null then raise exception 'bad_input'; end if;
  if p_approve is false and coalesce(p_note, '') = '' then raise exception 'reason_required'; end if;
  update kyc_checks set status = case when p_approve then 'approved' else 'rejected' end::check_status, decided_by = auth.uid(), decision_note = p_note, updated_at = now()
    where user_id = p_user and kind = p_kind and (status in ('rec_approve','rec_reject') or (r = 'owner' and status = 'pending'));
  if not found then raise exception 'bad_state'; end if;
  perform fn_audit('kyc_decided', jsonb_build_object('user', p_user, 'kind', p_kind, 'approve', p_approve));
end $$;

create function rpc_flag_recommend(p_id uuid, p_action text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is null or staff_role() not in ('support','owner') or p_action is null or p_action not in ('dismissed','warned','suspended') then raise exception 'not_allowed'; end if;
  update flags set status = 'recommended', rec_action = p_action, rec_by = auth.uid() where id = p_id and status = 'open';
  if not found then raise exception 'bad_state'; end if;
end $$;

create function rpc_flag_decide(p_id uuid, p_action text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare f flags;
begin
  if staff_role() is null or staff_role() not in ('reviewer','owner') or p_action is null or p_action not in ('dismissed','warned','suspended') then raise exception 'not_allowed'; end if;
  select * into f from flags where id = p_id for update;
  if f.id is null or (f.status <> 'recommended' and not (f.status = 'open' and staff_role() = 'owner')) then raise exception 'bad_state'; end if;
  update flags set status = p_action, decided_by = auth.uid() where id = p_id;
  if p_action = 'suspended' and f.user_id is not null then update profiles set suspended = true where id = f.user_id; end if;
  perform fn_audit('flag_decided', jsonb_build_object('flag', p_id, 'action', p_action));
end $$;

-- ---------- withdrawals ----------
create function rpc_request_withdrawal(p_amount bigint, p_bank uuid) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); pr profiles; b bank_accounts; new_id uuid;
begin
  select * into pr from profiles where id = u; select * into b from bank_accounts where id = p_bank and user_id = u;
  if pr.id is null or pr.role <> 'artisan' or not pr.verified or pr.suspended then raise exception 'not_verified'; end if;
  if b.id is null or not b.name_match then raise exception 'bank_name_mismatch'; end if;
  if p_amount < s('min_withdrawal') then raise exception 'below_minimum'; end if;
  perform fn_move(fn_acct('payable', u), fn_acct('withdrawal_hold', u), p_amount, 'withdrawal_request');   -- fails if more than the withdrawable balance
  insert into withdrawals(user_id, bank_account_id, amount) values (u, p_bank, p_amount) returning withdrawals.id into new_id;
  return new_id;
end $$;

create function rpc_withdrawal_decide(p_id uuid, p_approve boolean, p_reason text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare w withdrawals;
begin
  if staff_role() is null or staff_role() not in ('finance','owner') then raise exception 'not_allowed'; end if;
  if p_approve is null then raise exception 'bad_input'; end if;
  select * into w from withdrawals where id = p_id for update;
  if w.id is null or w.status <> 'pending' then raise exception 'bad_state'; end if;
  if p_approve then update withdrawals set status = 'approved', decided_by = auth.uid(), decided_at = now() where id = p_id;
  else
    if coalesce(p_reason, '') = '' then raise exception 'reason_required'; end if;
    perform fn_move(fn_acct('withdrawal_hold', w.user_id), fn_acct('payable', w.user_id), w.amount, 'withdrawal_rejected');
    update withdrawals set status = 'rejected', reason = p_reason, decided_by = auth.uid(), decided_at = now() where id = p_id;
  end if;
  perform fn_audit('withdrawal_decided', jsonb_build_object('withdrawal', p_id, 'approved', p_approve));
end $$;

-- ---------- reporting and settings ----------
create function rpc_my_balances() returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'wallet',   coalesce(sum(e.amount) filter (where a.kind = 'wallet' and a.owner_id = auth.uid()), 0),
    'escrow',   coalesce(sum(e.amount) filter (where a.kind in ('escrow','fee_hold') and j.owner_id = auth.uid()), 0),
    'payable',  coalesce(sum(e.amount) filter (where a.kind = 'payable' and a.owner_id = auth.uid()), 0),
    'reserve',  coalesce(sum(e.amount) filter (where a.kind = 'reserve' and a.owner_id = auth.uid()), 0),
    'withdrawal_pending', coalesce(sum(e.amount) filter (where a.kind = 'withdrawal_hold' and a.owner_id = auth.uid()), 0))
  from ledger_entries e join accounts a on a.id = e.account_id left join jobs j on j.id = a.job_id $$;

create function rpc_money_overview() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r jsonb;
begin
  if staff_role() is null or staff_role() not in ('finance','owner') then raise exception 'not_allowed'; end if;
  select jsonb_build_object(
    'platform_revenue', coalesce(sum(e.amount) filter (where a.kind = 'revenue'), 0),
    'owed_to_artisans', coalesce(sum(e.amount) filter (where a.kind in ('payable','reserve','withdrawal_hold')), 0),
    'reserve_held',     coalesce(sum(e.amount) filter (where a.kind = 'reserve'), 0),
    'customer_wallets', coalesce(sum(e.amount) filter (where a.kind = 'wallet'), 0),
    'in_escrow',        coalesce(sum(e.amount) filter (where a.kind in ('escrow','fee_hold') and j.status <> 'disputed'), 0),
    'frozen_in_disputes', coalesce(sum(e.amount) filter (where a.kind in ('escrow','fee_hold') and j.status = 'disputed'), 0))
  into r from ledger_entries e join accounts a on a.id = e.account_id left join jobs j on j.id = a.job_id;
  return r;
end $$;

create function rpc_set_setting(p_key text, p_value numeric) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if staff_role() is distinct from 'owner' then raise exception 'not_allowed'; end if;
  if p_key in ('fee_min','fee_max') and (
    (p_key = 'fee_min' and p_value > s('fee_max')) or
    (p_key = 'fee_max' and p_value < s('fee_min'))
  ) then raise exception 'invalid_fee_range'; end if;
  update settings set value = p_value where key = p_key;
  if not found then raise exception 'unknown_setting'; end if;
  perform fn_audit('setting_changed', jsonb_build_object('key', p_key, 'value', p_value));
end $$;

-- ---------- permissions ----------
do $$ declare r record;
begin
  for r in select p.oid::regprocedure as f, p.proname as n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.prokind = 'f' loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
    execute format('grant execute on function %s to service_role', r.f);
    if r.n like 'rpc\_%' or r.n in ('staff_role','reviews_revealed','job_under_review','is_counterparty','can_see_open_job','s') then
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;
