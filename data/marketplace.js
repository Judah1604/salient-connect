export const CATS=[["⚡","Electrician"],["🚿","Plumbing"],["🎨","Painting"],["🪚","Carpentry"],["❄️","AC Repair"],["🚗","Mechanic"]];
export const ARTISANS=[
 {id:1,name:"Michael Johnson",trade:"Electrician",rating:4.9,jobs:500,rate:8000,area:"Ikeja"},
 {id:2,name:"Chinedu Okafor",trade:"Plumbing",rating:4.8,jobs:320,rate:6500,area:"Lagos Mainland"},
 {id:3,name:"Amina Bello",trade:"Painting",rating:4.8,jobs:210,rate:7000,area:"Eti-Osa"},
 {id:4,name:"Tunde Adeyemi",trade:"Mechanic",rating:4.7,jobs:410,rate:9000,area:"Surulere"},
 {id:5,name:"Emeka Eze",trade:"Carpentry",rating:4.7,jobs:180,rate:7500,area:"Ikorodu"},
 {id:6,name:"Samuel Peters",trade:"AC Repair",rating:4.6,jobs:260,rate:10000,area:"Sagamu"}];
export const STATES={"Lagos":{"Agege":[6.618,3.32],"Ajeromi-Ifelodun":[6.45,3.338],"Alimosho":[6.61,3.25],"Amuwo-Odofin":[6.465,3.29],"Apapa":[6.448,3.359],"Badagry":[6.415,2.883],"Epe":[6.584,3.975],"Eti-Osa":[6.45,3.5],"Ibeju-Lekki":[6.45,3.95],"Ifako-Ijaiye":[6.67,3.3],"Ikeja":[6.6018,3.3515],"Ikorodu":[6.619,3.5105],"Kosofe":[6.59,3.39],"Lagos Island":[6.455,3.4],"Lagos Mainland":[6.5,3.38],"Mushin":[6.533,3.355],"Ojo":[6.467,3.18],"Oshodi-Isolo":[6.55,3.33],"Shomolu":[6.537,3.385],"Surulere":[6.4969,3.3569]},
"Ogun":{"Abeokuta North":[7.2,3.32],"Abeokuta South":[7.1475,3.3619],"Ado-Odo/Ota":[6.68,3.23],"Ewekoro":[6.93,3.22],"Ifo":[6.82,3.2],"Ijebu East":[6.8,4.1],"Ijebu North":[6.98,4.03],"Ijebu North East":[7.0,4.1],"Ijebu Ode":[6.82,3.92],"Ikenne":[6.87,3.71],"Imeko Afon":[7.45,2.95],"Ipokia":[6.54,2.86],"Obafemi Owode":[7.0,3.44],"Odeda":[7.23,3.52],"Odogbolu":[6.84,3.76],"Ogun Waterside":[6.58,4.35],"Remo North":[6.98,3.68],"Sagamu":[6.84,3.65],"Yewa North":[7.24,3.02],"Yewa South":[6.89,3.02]}};
export const AREAS=Object.assign({},...Object.values(STATES));
export const RATES={commission:0.12,repeat:0.08,service:0.03,inspection:0.10};
