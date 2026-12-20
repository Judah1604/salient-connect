export const RATES={commission:.12,repeat:.08,service:.03,inspection:.10};
export const STAFF=[
 {id:"s1",name:"Ngozi Eze",role:"Support Agent",p:["note","escalate","first"],tabs:["overview","disputes","flags","kyc","audit"],ds:["open","recommended"],da:"open",fs:["open","recommended"],fa:"open",d:"First reviewer. Examines disputes, flagged jobs and identity checks, then recommends a decision to the Senior Reviewer. Sees no money, company figures or rates."},
 {id:"s2",name:"Tunde Bakare",role:"Senior Reviewer",p:["note","escalate","rule","flags","kyc","amounts"],tabs:["overview","disputes","flags","kyc","audit"],ds:["recommended","ruled","closed"],da:"recommended",fs:["recommended","dismissed","warned","suspended"],fa:"recommended",d:"Final approver. Confirms or overrides the first reviewer’s recommendation on disputes, flagged jobs and identity checks. Sees case amounts but not company revenue. Cannot pay out."},
 {id:"s3",name:"Aisha Musa",role:"Finance Officer",p:["note","payout","wdapprove","amounts","revenue"],tabs:["overview","disputes","wd","rates","audit"],ds:["ruled","closed"],da:"ruled",fs:[],fa:"",d:"Pays out ruled disputes and approves withdrawals. Sees revenue and rates. Cannot review identity checks or decide disputes."},
 {id:"s4",name:"Bidemi Oyedele",role:"Owner",p:["*"],tabs:["overview","disputes","flags","kyc","wd","rates","audit"],ds:["open","recommended","ruled","closed"],da:"",fs:["open","recommended","dismissed","warned","suspended"],fa:"",d:"Full access, including rates and the complete audit log."}];
export const DISPUTES=[
 {id:"D-1041",job:"Rewire living room",cat:"Electrician",cust:"Acme Ltd (Business)",art:"Michael Johnson",by:"Customer",reason:"Poor workmanship",text:"Sockets in the lounge trip the breaker. The artisan says the old wiring is the cause.",labour:45000,parts:20000,escrow:48750,fee:1800,opened:"4 Dec 2026",status:"open",notes:[],hot:false},
 {id:"D-1042",job:"Repaint two bedrooms",cat:"Painting",cust:"Bimpe Adeyemi",art:"Amina Bello",by:"Artisan",reason:"Payment issue",text:"Work was finished on time but the customer has not approved the release for five days.",labour:55000,parts:25000,escrow:60000,fee:2100,opened:"6 Dec 2026",status:"open",notes:[],hot:false},
 {id:"D-1043",job:"Fix leaking pipes",cat:"Plumbing",cust:"Greenfield Foods Ltd (Business)",art:"Chinedu Okafor",by:"Customer",reason:"Price disagreement",text:"The final quote rose well above the estimate. The customer wants labour reduced.",labour:30000,parts:8000,escrow:28500,fee:1500,opened:"7 Dec 2026",status:"recommended",rec:{out:"split",pct:60,why:"The estimate allowed some variance, and the increase was partly justified by extra parts.",by:"Ngozi Eze"},notes:[],hot:false}];
export const FLAGS=[
 {id:"F-201",job:"Rewire living room",who:"Michael Johnson & Acme Ltd",flags:["blocked: phone number in chat","contact-share attempt"],risk:"High",status:"open"},
 {id:"F-202",job:"Install ceiling fans",who:"Tunde Adeyemi & Kemi Ola",flags:["declined: found another artisan"],risk:"Medium",status:"recommended",rec:{by:"Ngozi Eze",act:"warn"}},
 {id:"F-203",job:"Service split AC",who:"Samuel Peters & Lekan Ventures Ltd",flags:["contact-share attempt"],risk:"Low",status:"open"},
 {id:"F-204",job:"Fabricate gate",who:"Emeka Eze & Ayo Martins",flags:["declined: found another artisan","blocked: phone number in chat"],risk:"High",status:"open"}];
export const APPS=[
 {id:"K-301",name:"Ola Sparks",type:"Artisan",addr:"5 Allen Ave, Ikeja, Lagos",nin4:"8901",billDate:"2 Dec 2026",checks:{nin:"pending",photo:"pending",bill:"pending"}},
 {id:"K-302",name:"Kunle Welds",type:"Artisan",addr:"14 Market Rd, Sagamu, Ogun",nin4:"2217",billDate:"28 Nov 2026",checks:{nin:"approved",photo:"recA",bill:"pending"},recs:{photo:{by:"Ngozi Eze",why:""}}},
 {id:"K-303",name:"Bimpe Adeyemi",type:"Customer",addr:"22 Admiralty Way, Eti-Osa, Lagos",nin4:"5530",billDate:"1 Dec 2026",checks:{nin:"pending",photo:"pending",bill:"pending"}},
 {id:"K-304",name:"Greenfield Foods Ltd",type:"Business",rep:"Ifeanyi Obi",cac:"RC 884102",addr:"Plot 9, Ota Industrial Estate, Ogun",checks:{cac:"pending"}},
 {id:"K-305",name:"Dayo Paints",type:"Artisan",addr:"3 Lafenwa Rd, Abeokuta South, Ogun",nin4:"7745",billDate:"9 Aug 2026",checks:{nin:"approved",photo:"approved",bill:"rejected"},notes:{bill:"Document too old"}},
 {id:"K-306",name:"Michael Johnson",type:"Artisan",addr:"8 Obafemi Awolowo Way, Ikeja, Lagos",nin4:"1029",billDate:"20 Nov 2026",checks:{nin:"approved",photo:"approved",bill:"approved"}}];
export const WDS=[
 {id:"W-501",who:"Michael Johnson",amount:120000,bank:"GTBank",acct:"••••4821",acctName:"Michael Johnson",date:"8 Dec 2026",avail:210000,verified:true,status:"Pending"},
 {id:"W-502",who:"Amina Bello",amount:60000,bank:"Opay",acct:"••••1190",acctName:"Amina Bello",date:"9 Dec 2026",avail:45000,verified:true,status:"Pending"},
 {id:"W-503",who:"Ola Sparks",amount:15000,bank:"Kuda",acct:"••••7731",acctName:"Ola Sparks",date:"9 Dec 2026",avail:20000,verified:false,status:"Pending"},
 {id:"W-504",who:"Chinedu Okafor",amount:40000,bank:"Access Bank",acct:"••••0652",acctName:"C. Obi",date:"10 Dec 2026",avail:90000,verified:true,status:"Pending"}];
export const DONE=[{labour:60000,parts:25000,fee:2400,days:10},{labour:30000,parts:15000,fee:1500,days:25},{labour:70000,parts:30000,fee:3000,repeat:1,days:40},{labour:45000,parts:60000,fee:2100,days:70},{labour:90000,parts:50000,fee:3600,days:85},{labour:25000,parts:10000,fee:1500,repeat:1,days:15}];
export const ACTIVE_ESCROW=412500;
export const SL={open:"awaiting first review",recommended:"awaiting final decision",ruled:"awaiting release"};
const LOG=[];
