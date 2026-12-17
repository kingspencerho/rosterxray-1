#!/usr/bin/env node
// test-redzone-rows.mjs — guard 55. RED-ZONE TRIPS (list row 22) AND THE
// GOAL-LINE SPLIT (list row 23), added Dec 16 2026.
//
// THREE THINGS ARE PINNED.
// 1. THE COUNTING RULE, on a tiny hand-made play-by-play file run through the
//    real builder. A PAT sits at the 15 after every touchdown; if extra points
//    counted, every scoring drive would be a "red-zone trip" whether or not the
//    offense ever got there. A drive that reached the 18 and kicked a field goal
//    IS a trip. The split must ignore a game where the other back did not play.
// 2. THE SHIPPED FILE: every team ranked, ranks agree with the rates, a share
//    only above its gate, and the counts add up.
// 3. THE CARD: it reads the season being played (it read 2025 until today), the
//    team rank stays out of card.redzone (that array feeds "he owns the scoring
//    work" sentences, and a team rank is not his share), and the weekly refresh
//    runs the builder so the file does not go stale again.
import { readFileSync, writeFileSync, mkdtempSync } from "fs";
import { execFileSync } from "child_process";
import { tmpdir } from "os";
import { join } from "path";

let fail = 0;
const ok = (m, c) => { console.log(`  ${c ? "ok  " : "FAIL"} ${m}`); if (!c) fail++; };

// ---- 1. the counting rule, through the real builder ----
const dir = mkdtempSync(join(tmpdir(), "rz-"));
const H = "season_type,game_id,posteam,yardline_100,two_point_attempt,pass_attempt,sack,receiver_player_id,rush_attempt,rusher_player_id,complete_pass,play_type,fixed_drive,drive";
const P = (g, t, yl, d, kind, id) => {
  const run = kind === "run", pass = kind === "pass";
  return ["REG", g, t, yl, 0, pass ? 1 : 0, 0, pass ? id : "", run ? 1 : 0, run ? id : "",
    pass ? 1 : 0, kind, d, d].join(",");
};
const rows = [H,
  // Game 1, team AAA. Drive 1: TD from the 3 by back A, then a PAT at the 15.
  P("g1", "AAA", 40, 1, "run", "A"), P("g1", "AAA", 3, 1, "run", "A"), P("g1", "AAA", 15, 1, "extra_point", ""),
  // Drive 2: a 45-yard touchdown run, then the PAT at the 15. The PAT is its
  // ONLY row inside the 20, so counting PATs would wrongly make this a trip.
  P("g1", "AAA", 45, 2, "run", "B"), P("g1", "AAA", 15, 2, "extra_point", ""),
  // Drive 3: field goal from the 18 is a red-zone trip.
  P("g1", "AAA", 18, 3, "field_goal", ""),
  // Back B touches the ball in game 1 too, so game 1 is a "both active" game.
  P("g1", "AAA", 4, 4, "run", "B"),
  // Game 2: back B is out; back A takes 4 goal-line carries. Must NOT count in the split.
  P("g2", "AAA", 2, 1, "run", "A"), P("g2", "AAA", 2, 1, "run", "A"),
  P("g2", "AAA", 1, 1, "run", "A"), P("g2", "AAA", 1, 1, "run", "A"),
  P("g2", "AAA", 50, 2, "pass", "W"),
  // A second team so the rank has something to compare: one trip in two games.
  P("g1", "BBB", 10, 1, "run", "C"), P("g2", "BBB", 60, 1, "run", "C"),
];
// Pad each back past the builder's 5-opportunity gate with red-zone carries
// outside the 5 in a both-active game, so both players are emitted.
for (let i = 0; i < 8; i++) rows.push(P("g1", "AAA", 12, 5 + i, "run", i % 2 ? "A" : "B"));
for (let i = 0; i < 5; i++) rows.push(P("g1", "BBB", 12, 5 + i, "run", "C"));
writeFileSync(join(dir, "pbp.csv"), rows.join("\n") + "\n");
writeFileSync(join(dir, "week.csv"), "player_id,player_display_name,position\nA,Back Alpha,RB\nB,Back Bravo,RB\nC,Back Charlie,RB\nW,Wide Out,WR\n");
const out = join(dir, "rz.json");
let fx = null;
try {
  execFileSync("python3", ["scripts/build-redzone.py", join(dir, "pbp.csv"), join(dir, "week.csv"), out, "2026"], { stdio: "pipe" });
  fx = JSON.parse(readFileSync(out, "utf8"));
} catch (e) { console.log(String(e.stderr || e)); }
ok("the builder runs on a hand-made play-by-play file", !!fx);
if (fx) {
  const A = fx.teams.AAA;
  // Game 1: drives 1 (TD from the 3), 3 (FG at 18), 4 (run at 4), 5-12 (runs at 12).
  // Game 2: drive 1. Drive 2 of game 1 never got inside the 20.
  ok("a PAT does not make a drive a red-zone trip, a field goal from the 18 does (AAA: 12 trips)", A.rz_drives === 12);
  ok("trips a game divides by games played (AAA: 12 in 2 = 6)", A.games === 2 && A.rz_drives_pg === 6);
  ok("rank 1 is the team that gets there most", A.rz_drives_rank === 1 && fx.teams.BBB.rz_drives_rank === 2);
  const a = fx.players["back alpha"]?.gl_split, b = fx.players["back bravo"]?.gl_split;
  ok("each back of a shared backfield gets a split naming the other", a?.partner === "Back Bravo" && b?.partner === "Back Alpha");
  ok("the split counts only games where both backs touched the ball (A: 1 of 2, not 5 of 6)",
    a?.games === 1 && a.i5_car === 1 && a.team_i5_car === 2 && b?.i5_car === 1);
  ok("below the team gate the split carries counts and no share", a && a.i5_car_sh === undefined);
  ok("a lone back with no partner gets no split", fx.players["back charlie"] && !fx.players["back charlie"].gl_split);
}

// ---- 2. the shipped file ----
const RZ = JSON.parse(readFileSync("grading/data/redzone_2026.json", "utf8"));
const T = Object.values(RZ.teams);
ok("the shipped file is the 2026 season", RZ._meta.season === 2026);
ok("all 32 offenses carry trips a game and a rank", T.length === 32 && T.every(t => t.rz_drives_pg > 0 && t.rz_drives_rank >= 1 && t.rz_drives_rank <= 32));
ok("a higher rate never has a worse rank", T.every(x => T.every(y => !(x.rz_drives_pg > y.rz_drives_pg) || x.rz_drives_rank < y.rz_drives_rank)));
ok("trips a game sits in a believable range (1 to 7)", T.every(t => t.rz_drives_pg >= 1 && t.rz_drives_pg <= 7));
const G = RZ._meta.gates.min_gl_team_i5_car;
const S = Object.values(RZ.players).filter(p => p.gl_split);
ok("the goal-line gate is recorded in the file", Number.isInteger(G) && G > 0);
ok("splits exist, and only on running backs", S.length > 0 && S.every(p => p.pos === "RB"));
ok("a split's two backs never exceed the team's carries", S.every(p => p.gl_split.i5_car + p.gl_split.partner_i5_car <= p.gl_split.team_i5_car));
ok("a split share appears only at or above the gate, and equals the count over the total",
  S.every(p => p.gl_split.i5_car_sh === undefined
    ? p.gl_split.team_i5_car < G
    : p.gl_split.team_i5_car >= G && Math.abs(p.gl_split.i5_car_sh - p.gl_split.i5_car / p.gl_split.team_i5_car) < 0.001));

// ---- 3. the card and the refresh ----
const app = readFileSync("App.jsx", "utf8");
const twin = readFileSync("App.jsx.jsx", "utf8");
const sh = readFileSync("scripts/refresh-inseason.sh", "utf8");
ok("App.jsx and App.jsx.jsx are identical", app === twin);
ok("the card reads this season's red-zone file", app.includes("import REDZONE from './grading/data/redzone_2026.json'"));
ok("no red-zone sentence is pinned to 2025", !/2025 RED-ZONE OPPORTUNITY|describes 2025 deployment|red-zone \$\{[^}]+\} in 2025/.test(app));
ok("the team rank lives in card.redzoneTeam, never pushed into card.redzone",
  /card\.redzoneTeam = \{ label:/.test(app) && !/card\.redzone\.push\(\{ key: "rz_drives"/.test(app));
ok("the red-zone section renders the team row and the rows", /card\.redzoneTeam && <CardMetricRow \{\.\.\.card\.redzoneTeam\}/.test(app));
ok("the goal-line split is running backs only and keeps its count beside any share",
  /pos === "RB" && sp && sp\.games > 0/.test(app) && /value: `\$\{sp\.i5_car\} of \$\{sp\.team_i5_car\}`/.test(app));
ok("both new rows have a glossary entry", /\n  rz_drives: \{\n    term:/.test(app) && /\n  gl_split: \{\n    term:/.test(app));
ok("the weekly refresh runs the red-zone builder on the season's pbp",
  /build-redzone\.py" "\$TMP\/pbp\.csv\.gz" "\$TMP\/week\.csv"[\s\S]{0,80}redzone_\$SEASON\.json" "\$SEASON"/.test(sh));

console.log(fail ? `\n${fail} FAILED` : "\nall red-zone row checks pass");
process.exit(fail ? 1 : 0);
