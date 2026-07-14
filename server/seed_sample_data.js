/**
 * Sample data seeder for the Arecanut Auction platform.
 *
 * Creates a realistic demo dataset (Karnataka arecanut belt):
 *   - 3 approved farmers + 3 approved traders
 *   - 1 pending farmer + 1 pending trader (awaiting admin approval)
 *   - 12 auctions: 4 live (active) + 8 finished (completed, each with a winner)
 *       * 2 of the live auctions already have trader bids, 2 are empty
 *   - 8 transactions (one per completed auction): 6 paid + 2 pending
 *
 * Re-runnable: it first clears all Auctions/Bids/Transactions and every
 * non-admin User, then inserts the fresh dataset. The admin account is kept.
 *
 * Run from the server/ directory:   node seed_sample_data.js
 */

const { Op } = require("sequelize");
const { sequelize, User, Auction, Bid, Transaction } = require("./models");
require("dotenv").config({ path: "./.env" });

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------
const PASSWORD = "password123"; // shared password for every sample account

const now = new Date();
const daysAgo = (d) => new Date(now.getTime() - d * 24 * 60 * 60 * 1000);
const daysAhead = (d) => new Date(now.getTime() + d * 24 * 60 * 60 * 1000);
const hoursAfter = (date, h) => new Date(date.getTime() + h * 60 * 60 * 1000);

// ---------------------------------------------------------------------------
// People (real Karnataka names from the arecanut-growing regions)
// ---------------------------------------------------------------------------
const farmers = [
  { key: "F1", name: "Manjunath Hegde", email: "manjunath@arecanut.com", phone: "9880012345", farmLocation: "Sagar, Shivamogga", isApproved: true },
  { key: "F2", name: "Ganesh Bhat",     email: "ganesh@arecanut.com",    phone: "9845023456", farmLocation: "Sirsi, Uttara Kannada", isApproved: true },
  { key: "F3", name: "Ramesh Gowda",    email: "ramesh@arecanut.com",    phone: "9448034567", farmLocation: "Tirthahalli, Shivamogga", isApproved: true },
  // pending approval
  { key: "F4", name: "Shivakumar Naik", email: "shivakumar@arecanut.com", phone: "9611045678", farmLocation: "Sringeri, Chikkamagaluru", isApproved: false },
];

const traders = [
  { key: "T1", name: "Prakash Shetty", email: "prakash@arecanut.com", phone: "9902056789", apmcLicense: "APMC-DK-1042", isApproved: true },
  { key: "T2", name: "Vasanth Kamath", email: "vasanth@arecanut.com", phone: "9740067890", apmcLicense: "APMC-UDP-2087", isApproved: true },
  { key: "T3", name: "Suresh Rai",     email: "suresh@arecanut.com",  phone: "9535078901", apmcLicense: "APMC-DK-3125", isApproved: true },
  // pending approval
  { key: "T4", name: "Naveen Poojary", email: "naveen@arecanut.com",  phone: "9663089012", apmcLicense: "APMC-UDP-4210", isApproved: false },
];

// ---------------------------------------------------------------------------
// Auctions
//   startedDaysAgo / endedDaysAgo  -> completed (finished) auctions
//   endsInDays                     -> live (active) auctions
//   bids: [{ trader, amount, hoursIntoAuction }]  (highest = winner / current bid)
//   payment: "paid" | "pending"    -> only for completed auctions
// ---------------------------------------------------------------------------
const completedAuctions = [
  { farmer: "F1", variety: "Chali",     quantity: 200, qualityGrade: "Grade A", basePrice: 400, location: "Sagar, Shivamogga",       startedDaysAgo: 10, endedDaysAgo: 4,
    bids: [ { trader: "T3", amount: 428 }, { trader: "T1", amount: 465 } ], payment: "paid", paymentMethod: "upi" },
  { farmer: "F2", variety: "Bette",     quantity: 150, qualityGrade: "Grade B", basePrice: 350, location: "Sirsi, Uttara Kannada",   startedDaysAgo: 9,  endedDaysAgo: 3,
    bids: [ { trader: "T1", amount: 372 }, { trader: "T2", amount: 398 } ], payment: "paid", paymentMethod: "bank_transfer" },
  { farmer: "F3", variety: "Kempu Gotu", quantity: 300, qualityGrade: "Grade A", basePrice: 420, location: "Tirthahalli, Shivamogga", startedDaysAgo: 9,  endedDaysAgo: 3,
    bids: [ { trader: "T2", amount: 451 }, { trader: "T3", amount: 488 } ], payment: "paid", paymentMethod: "upi" },
  { farmer: "F1", variety: "Saraku",    quantity: 250, qualityGrade: "Grade B", basePrice: 300, location: "Sagar, Shivamogga",       startedDaysAgo: 8,  endedDaysAgo: 2,
    bids: [ { trader: "T3", amount: 318 }, { trader: "T2", amount: 342 } ], payment: "paid", paymentMethod: "cash" },
  { farmer: "F2", variety: "Gorabalu",  quantity: 180, qualityGrade: "Grade C", basePrice: 280, location: "Sirsi, Uttara Kannada",   startedDaysAgo: 7,  endedDaysAgo: 2,
    bids: [ { trader: "T2", amount: 296 }, { trader: "T1", amount: 315 } ], payment: "paid", paymentMethod: "upi" },
  { farmer: "F3", variety: "Chali",     quantity: 220, qualityGrade: "Grade A", basePrice: 410, location: "Tirthahalli, Shivamogga", startedDaysAgo: 6,  endedDaysAgo: 1,
    bids: [ { trader: "T1", amount: 440 }, { trader: "T3", amount: 470 } ], payment: "paid", paymentMethod: "bank_transfer" },
  { farmer: "F1", variety: "Bette",     quantity: 160, qualityGrade: "Grade B", basePrice: 360, location: "Sagar, Shivamogga",       startedDaysAgo: 6,  endedDaysAgo: 1,
    bids: [ { trader: "T2", amount: 384 }, { trader: "T1", amount: 405 } ], payment: "pending" },
  { farmer: "F2", variety: "Chali",     quantity: 275, qualityGrade: "Grade A", basePrice: 430, location: "Sirsi, Uttara Kannada",   startedDaysAgo: 5,  endedDaysAgo: 1,
    bids: [ { trader: "T3", amount: 462 }, { trader: "T2", amount: 495 } ], payment: "pending" },
];

const liveAuctions = [
  // 2 live auctions where traders have started bidding
  { farmer: "F3", variety: "Chali",      quantity: 210, qualityGrade: "Grade A", basePrice: 415, location: "Tirthahalli, Shivamogga", startedDaysAgo: 1, endsInDays: 2,
    bids: [ { trader: "T1", amount: 435 }, { trader: "T2", amount: 448 } ] },
  { farmer: "F1", variety: "Kempu Gotu", quantity: 190, qualityGrade: "Grade B", basePrice: 370, location: "Sagar, Shivamogga",       startedDaysAgo: 1, endsInDays: 3,
    bids: [ { trader: "T3", amount: 385 }, { trader: "T1", amount: 402 } ] },
  // 2 live auctions with no bids yet
  { farmer: "F2", variety: "Bette",      quantity: 240, qualityGrade: "Grade B", basePrice: 355, location: "Sirsi, Uttara Kannada",   startedDaysAgo: 1, endsInDays: 1, bids: [] },
  { farmer: "F3", variety: "Saraku",     quantity: 260, qualityGrade: "Grade C", basePrice: 290, location: "Tirthahalli, Shivamogga", startedDaysAgo: 1, endsInDays: 4, bids: [] },
];

// ---------------------------------------------------------------------------
// Seed
// ---------------------------------------------------------------------------
async function seed() {
  await sequelize.authenticate();
  console.log("Connected to database.");
  await sequelize.sync();

  // --- Reset (keep the admin account) ---
  console.log("Clearing existing auctions, bids, transactions and non-admin users...");
  await Transaction.destroy({ where: {}, truncate: false });
  await Bid.destroy({ where: {}, truncate: false });
  await Auction.destroy({ where: {}, truncate: false });
  await User.destroy({ where: { role: { [Op.ne]: "admin" } } });

  // --- Users (created individually so the password-hashing hook runs) ---
  const users = {}; // key -> User instance
  for (const f of farmers) {
    users[f.key] = await User.create({
      name: f.name, email: f.email, password: PASSWORD, role: "farmer",
      phone: f.phone, farmLocation: f.farmLocation, isApproved: f.isApproved,
    });
  }
  for (const t of traders) {
    users[t.key] = await User.create({
      name: t.name, email: t.email, password: PASSWORD, role: "trader",
      phone: t.phone, apmcLicense: t.apmcLicense, isApproved: t.isApproved,
    });
  }
  console.log(`Created ${farmers.length} farmers and ${traders.length} traders.`);

  // --- Completed auctions (each with a winner + transaction) ---
  let txPaid = 0, txPending = 0;
  for (const a of completedAuctions) {
    const start = daysAgo(a.startedDaysAgo);
    const end = daysAgo(a.endedDaysAgo);
    const highest = a.bids.reduce((m, b) => (b.amount > m.amount ? b : m), a.bids[0]);

    const auction = await Auction.create({
      farmerId: users[a.farmer].id,
      variety: a.variety, quantity: a.quantity, qualityGrade: a.qualityGrade,
      basePrice: a.basePrice, currentHighestBid: highest.amount,
      location: a.location, startTime: start, endTime: end, status: "completed",
    });

    // bids (spread across the auction window, ending just before close)
    for (let i = 0; i < a.bids.length; i++) {
      const b = a.bids[i];
      const t = hoursAfter(start, 6 * (i + 1));
      await Bid.create({ auctionId: auction.id, traderId: users[b.trader].id, amount: b.amount, time: t });
    }

    await Transaction.create({
      auctionId: auction.id,
      farmerId: users[a.farmer].id,
      traderId: users[highest.trader].id,
      finalAmount: highest.amount,
      paymentStatus: a.payment === "paid" ? "paid" : "pending",
      paymentMethod: a.payment === "paid" ? a.paymentMethod : null,
      transactionDate: hoursAfter(end, 3),
    });
    if (a.payment === "paid") txPaid++; else txPending++;
  }
  console.log(`Created ${completedAuctions.length} completed auctions with transactions (${txPaid} paid, ${txPending} pending).`);

  // --- Live (active) auctions ---
  let liveWithBids = 0, liveEmpty = 0;
  for (const a of liveAuctions) {
    const start = daysAgo(a.startedDaysAgo);
    const end = daysAhead(a.endsInDays);
    const highest = a.bids.length ? a.bids.reduce((m, b) => (b.amount > m.amount ? b : m), a.bids[0]) : null;

    const auction = await Auction.create({
      farmerId: users[a.farmer].id,
      variety: a.variety, quantity: a.quantity, qualityGrade: a.qualityGrade,
      basePrice: a.basePrice, currentHighestBid: highest ? highest.amount : 0,
      location: a.location, startTime: start, endTime: end, status: "active",
    });

    for (let i = 0; i < a.bids.length; i++) {
      const b = a.bids[i];
      const t = hoursAfter(start, 4 * (i + 1));
      await Bid.create({ auctionId: auction.id, traderId: users[b.trader].id, amount: b.amount, time: t });
    }
    if (a.bids.length) liveWithBids++; else liveEmpty++;
  }
  console.log(`Created ${liveAuctions.length} live auctions (${liveWithBids} with bids, ${liveEmpty} empty).`);

  // --- Summary ---
  console.log("\n================ LOGIN CREDENTIALS ================");
  console.log(`(password for every sample account below: ${PASSWORD})\n`);
  console.log("APPROVED FARMERS:");
  farmers.filter((f) => f.isApproved).forEach((f) => console.log(`  ${f.name.padEnd(18)} ${f.email}`));
  console.log("\nAPPROVED TRADERS:");
  traders.filter((t) => t.isApproved).forEach((t) => console.log(`  ${t.name.padEnd(18)} ${t.email}`));
  console.log("\nPENDING APPROVAL (visible in admin -> User Approvals):");
  [...farmers, ...traders].filter((u) => !u.isApproved).forEach((u) =>
    console.log(`  ${u.name.padEnd(18)} ${u.email.padEnd(28)} (${u.apmcLicense ? "trader" : "farmer"})`));
  console.log("\nADMIN:  admin@arecanut.com / adminpassword123");
  console.log("===================================================\n");
  console.log("Done.");
}

seed()
  .catch((err) => { console.error("Seeding failed:", err); process.exitCode = 1; })
  .finally(async () => { await sequelize.close(); });
