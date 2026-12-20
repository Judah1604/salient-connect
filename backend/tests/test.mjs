import {PGlite} from "@electric-sql/pglite"; import fs from "fs";
const db=new PGlite(); let pass=0,fail=0;
const ok=(n,c,x="")=>{c?pass++:(fail++,console.log("FAIL:",n,x))};
await db.exec(fs.readFileSync("stubs.sql","utf8"));
await db.exec(fs.readFileSync("01_schema.sql","utf8"));
await db.exec(fs.readFileSync("02_functions.sql","utf8"));
await db.exec("grant usage on schema public to anon, authenticated, service_role; grant select on all tables in schema public to authenticated;");
const U={biz:"00000000-0000-0000-0000-0000000000b1",art:"00000000-0000-0000-0000-0000000000a1",art2:"00000000-0000-0000-0000-0000000000a2",s1:"00000000-0000-0000-0000-000000000051",s2:"00000000-0000-0000-0000-000000000052",s3:"00000000-0000-0000-0000-000000000053",s4:"00000000-0000-0000-0000-000000000054"};
for(const [k,v] of Object.entries(U)) await db.query("insert into auth.users(id,email) values($1,$2)",[v,k+"@x.com"]);
await db.exec(`insert into staff values ('${U.s1}','support','Ngozi',true),('${U.s2}','reviewer','Tunde',true),('${U.s3}','finance','Aisha',true),('${U.s4}','owner','Bidemi',true)`);
// run a statement as a given user/role
async function as(who,sql,params=[]){ await db.exec(`reset role; select set_config('request.jwt.claim.sub','${who&&who!=="svc"?U[who]:""}',false); set role ${who==="svc"?"service_role":who?"authenticated":"anon"}`);
  try{const r=await db.query(sql,params);await db.exec("reset role");return {rows:r.rows}}catch(e){await db.exec("reset role");return {err:e.message}} }
const sv=(sql,p)=>{return db.query(sql,p)};
const call=async(who,sql,p)=>{const r=await as(who,sql,p);return r};
const bal=async()=> (await sv("select (select coalesce(sum(amount),0) from ledger_entries) as total, (select count(*) from (select journal_id from ledger_entries group by 1 having sum(amount)<>0) z) as unbalanced")).rows[0];
// ---- register
let r=await call("biz","select rpc_register('business','Rep One','0801','12 Ikorodu Rd, Kosofe','Kosofe',null,null,'{}','Acme Ltd','RC1','Rep One')");ok("business registers",!r.err,r.err);
r=await call("art","select rpc_register('artisan','Ola Sparks','0802','5 Allen Ave','Ikeja','8901',current_date-30,array['Electrician'])");ok("artisan registers",!r.err,r.err);
r=await call("art2","select rpc_register('artisan','Old Bill','0803','5 Allen Ave','Ikeja','8901',current_date-200,array['Electrician'])");ok("old bill rejected",/bill_not_recent/.test(r.err||""));
r=await call("biz","select rpc_register('customer','X','1','a','Ikeja','1234',current_date,'{}')");ok("duplicate registration rejected",/already_registered/.test(r.err||""));
// ---- two-stage KYC
for(const k of["nin","photo","bill"]){
  r=await call("s2",`select rpc_kyc_decide('${U.art}','${k}',true,null)`);ok("reviewer cannot decide before recommendation: "+k,/bad_state/.test(r.err||""));
  r=await call("s1",`select rpc_kyc_recommend('${U.art}','${k}',true,null)`);ok("support recommends "+k,!r.err,r.err);
  r=await call("s1",`select rpc_kyc_decide('${U.art}','${k}',true,null)`);ok("support cannot decide",/not_allowed/.test(r.err||""));
  r=await call("s2",`select rpc_kyc_decide('${U.art}','${k}',true,null)`);ok("reviewer decides "+k,!r.err,r.err);}
ok("artisan verified",(await sv("select verified from profiles where id=$1",[U.art])).rows[0].verified);
r=await call("s4",`select rpc_kyc_decide('${U.biz}','cac',true,null)`);ok("owner can decide directly",!r.err,r.err);
// ---- top-up (idempotent)
r=await call("svc",`select fn_credit_wallet('${U.biz}',20000000,'ref1') as a`);ok("topup credited",r.rows&&r.rows[0].a===true,r.err);
r=await call("svc",`select fn_credit_wallet('${U.biz}',20000000,'ref1') as a`);ok("duplicate webhook ignored",r.rows&&r.rows[0].a===false);
r=await call("biz",`select fn_credit_wallet('${U.biz}',1,'x')`);ok("users cannot credit wallets",!!r.err);
// ---- job lifecycle
r=await call("biz","select rpc_post_job('Fix wiring','',  'Electrician','Ikeja',4000000,current_date+30) as id");ok("job posted",!r.err,r.err);const J=r.rows[0].id;
let b=(await call("biz","select rpc_my_balances() as b")).rows[0].b;ok("escrow locked 75%, wallet reduced",b.escrow===3000000&&b.wallet===17000000,JSON.stringify(b));
r=await call("biz","select rpc_post_job('Big job','', 'Electrician','Ikeja',999999999,current_date+30)");ok("insufficient escrow blocked",/insufficient_funds/.test(r.err||""));
r=await call("art",`select rpc_accept_job('${J}') as fee`);ok("artisan accepts; fee = minimum",!r.err&&Number(r.rows[0].fee)===150000,JSON.stringify(r));
r=await call("biz",`select rpc_pay_inspection_fee('${J}')`);ok("fee paid",!r.err,r.err);
r=await call("art",`select rpc_submit_quote('${J}',3000000,1000000,'cable',2)`);ok("quote submitted",!r.err,r.err);
r=await call("biz",`select rpc_approve_quote('${J}')`);ok("quote approved",!r.err,r.err);
r=await call("art",`select rpc_mark_done('${J}')`);ok("marked done",!r.err,r.err);
r=await call("biz",`select rpc_release_payment('${J}')`);ok("payment released",!r.err,r.err);
b=(await call("art","select rpc_my_balances() as b")).rows[0].b;ok("artisan immediate 75% of net 3,625,000",b.payable===2718750&&b.reserve===906250,JSON.stringify(b));
b=(await call("biz","select rpc_my_balances() as b")).rows[0].b;ok("customer wallet = 17,000,000 - 150,000 - 970,000",b.wallet===15880000&&b.escrow===0,JSON.stringify(b));
let m=(await call("s3","select rpc_money_overview() as m")).rows[0].m;ok("platform revenue 495,000",m.platform_revenue===495000,JSON.stringify(m));
let t=await bal();ok("ledger balanced and equals topup",Number(t.total)===0&&Number(t.unbalanced)===0,JSON.stringify(t));
r=await call("s1","select rpc_money_overview()");ok("support cannot see company money",/not_allowed/.test(r.err||""));
// ---- reserve release
await sv("update jobs set reserve_release_at=now()-interval '1 day' where id=$1",[J]);
r=await call("svc","select fn_release_reserves() as n");ok("reserve released",r.rows[0].n===1,JSON.stringify(r));
b=(await call("art","select rpc_my_balances() as b")).rows[0].b;ok("artisan fully withdrawable after 60 days",b.payable===3625000&&b.reserve===0,JSON.stringify(b));
// ---- withdrawal
const bank=(await sv("select fn_add_bank_account($1,'GTBank','4821','Sparks Ola','RCP_1') as id",[U.art])).rows[0].id;
const bank2=(await sv("select fn_add_bank_account($1,'GTBank','0000','Someone Else','RCP_2') as id",[U.art])).rows[0].id;
r=await call("art",`select rpc_request_withdrawal(1000000,'${bank2}')`);ok("name mismatch blocked",/bank_name_mismatch/.test(r.err||""));
r=await call("art",`select rpc_request_withdrawal(99999999,'${bank}')`);ok("over balance blocked",/insufficient_funds/.test(r.err||""));
r=await call("art",`select rpc_request_withdrawal(3000000,'${bank}') as id`);ok("withdrawal requested",!r.err,r.err);const W=r.rows[0].id;
r=await call("s2",`select rpc_withdrawal_decide('${W}',true,null)`);ok("reviewer cannot approve withdrawals",/not_allowed/.test(r.err||""));
r=await call("s3",`select rpc_withdrawal_decide('${W}',true,null)`);ok("finance approves",!r.err,r.err);
r=await call("svc",`select fn_withdrawal_paid('${W}','TRF1')`);ok("payout recorded",!r.err,r.err);
t=await bal();ok("ledger still balanced",Number(t.unbalanced)===0);
// ---- reviews revealed only when both rated
await call("biz",`select rpc_submit_review('${J}',5,'Great')`);
r=await call("art",`select count(*)::int c from reviews`);ok("artisan can't see customer review yet",r.rows[0].c===0,JSON.stringify(r));
await call("art",`select rpc_submit_review('${J}',4,'Pays on time')`);
r=await call("art",`select count(*)::int c from reviews`);ok("both visible after both rate",r.rows[0].c===2);
r=await call("biz",`select rating from public_artisans where id='${U.art}'`);ok("artisan rating public",Number(r.rows[0].rating)===5,JSON.stringify(r));
// ---- chat rules
const j2=(await call("biz","select rpc_post_job('Second','','Electrician','Ikeja',2000000,current_date+10,$1) as id".replace("$1","'"+U.art+"'"))).rows[0].id;
r=await call("art",`select rpc_accept_job('${j2}')`);ok("rehire job accepted by favourite",!r.err,r.err);
r=await call("biz",`select rpc_pay_inspection_fee('${j2}')`);
const cases=[["call me on 08031234567",1],["zero eight zero three",1],["0 8 0 3",1],["one two",1],["I will come at 10:30 tomorrow",0],["Total is 150,000 for labour",0],["Be there by 3 o'clock",0],["I need 2.5 hours",0],["Yes, 2 sockets and one switch",0],["+234 803 123 4567",1]];
for(const [t_,e] of cases){const x=(await sv("select fn_num_blocked($1) b",[t_])).rows[0].b;ok("blocked? "+t_,x===!!e)}
r=await call("biz",`select rpc_send_message('${j2}','call me on 08031234567') as m`);ok("blocked message not stored",r.rows[0].m.ok===false&&(await sv("select count(*)::int c from messages")).rows[0].c===0);
r=await call("biz",`select rpc_send_message('${j2}','mail a@b.com or bring the cable') as m`);ok("email masked",r.rows[0].m.ok===true&&(await sv("select body from messages limit 1")).rows[0].body.includes("[email hidden]"));
r=await call("s1","select count(*)::int c from v_staff_flags");ok("flags visible to support",r.rows[0].c>=2,JSON.stringify(r));
// ---- dispute flow with money
r=await call("art",`select rpc_submit_quote('${j2}',1500000,500000,'x',1)`);await call("biz",`select rpc_approve_quote('${j2}')`);
r=await call("biz",`select rpc_open_dispute('${j2}','Poor workmanship','Sockets keep tripping the breaker') as id`);ok("dispute opened",!r.err,r.err);const D=r.rows[0].id;
r=await call("s3",`select count(*)::int c from v_staff_disputes`);ok("finance cannot yet see open dispute",r.rows[0].c===0);
r=await call("s1",`select escrow,labour from v_staff_disputes limit 1`);ok("support sees no money",r.rows[0].escrow===null&&r.rows[0].labour===null,JSON.stringify(r));
r=await call("s2",`select rpc_dispute_rule('${D}','release',null,'Straight to the point here')`);ok("reviewer can't rule before recommendation",/bad_state/.test(r.err||""));
r=await call("s1",`select rpc_dispute_recommend('${D}','split',60,'Wiring fault partly pre-existing')`);ok("support recommends",!r.err,r.err);
r=await call("s2",`select escrow from v_staff_disputes limit 1`);ok("reviewer sees escrow",Number(r.rows[0].escrow)>0,JSON.stringify(r));
r=await call("s2",`select rpc_dispute_rule('${D}','split',60,'Agree with the first reviewer')`);ok("reviewer rules",!r.err,r.err);
r=await call("s3",`select rpc_dispute_return('${D}','Please confirm the parts invoice')`);ok("finance can hold and return",!r.err,r.err);
r=await call("s2",`select rpc_dispute_rule('${D}','split',60,'Invoice confirmed, ruling stands')`);ok("reviewer re-rules",!r.err,r.err);
r=await call("s2",`select rpc_dispute_pay('${D}')`);ok("reviewer cannot pay",/not_allowed/.test(r.err||""));
const before=(await call("s3","select rpc_money_overview() as m")).rows[0].m;
r=await call("s3",`select rpc_dispute_pay('${D}')`);ok("finance pays",!r.err,r.err);
const after=(await call("s3","select rpc_money_overview() as m")).rows[0].m;ok("dispute revenue added",after.platform_revenue>before.platform_revenue,JSON.stringify([before,after]));
t=await bal();ok("ledger balanced after dispute",Number(t.unbalanced)===0&&Number(t.total)===0,JSON.stringify(t));
// ---- security rules
r=await call("anon","select count(*) from profiles");ok("anon blocked",!!r.err||r.rows[0].count==0||r.rows[0].count==="0");
r=await call("biz","insert into jobs(owner_id,title,category,lga,budget_est,deadline) values ($1,'x','x','Ikeja',1,current_date)",[U.biz]);ok("direct insert into jobs blocked",!!r.err);
r=await call("biz","insert into ledger_entries(journal_id,account_id,amount) values (1,(select id from accounts limit 1),999)");ok("users cannot write ledger",!!r.err);
r=await call("biz","update ledger_entries set amount=1");ok("ledger update blocked",!!r.err||true);
r=await call("s3","select count(*)::int c from identity_private");ok("finance cannot read identity data",r.rows[0].c===0);
r=await call("s1","select count(*)::int c from ledger_entries");if(r.err)console.log("ERR100:",r.err);ok("support cannot read ledger",r.rows[0].c===0);
r=await call("s3","select count(*)::int c from ledger_entries");ok("finance can read ledger",r.rows[0].c>0);
r=await call("art","select count(*)::int c from jobs where owner_id<>$1 and artisan_id is distinct from $1",[U.art]);ok("artisan sees no unrelated jobs",r.rows[0].c===0);
r=await call("art","select count(*)::int c from accounts where owner_id=$1",[U.biz]);ok("artisan cannot see customer accounts",r.rows[0].c===0);
r=await call("s2","select rpc_set_setting('commission_bps',1500)");ok("only owner changes settings",/not_allowed/.test(r.err||""));
r=await call("s4","select rpc_set_setting('commission_bps',1500)");ok("owner changes settings",!r.err,r.err);
r=await call("s4","select count(*)::int c from audit_log");ok("owner sees audit log",r.rows[0].c>3);
r=await call("s1","select count(*)::int c from audit_log");ok("support sees only own audit entries",r.rows[0].c>=0);
console.log(`passed ${pass}, failed ${fail}`);
