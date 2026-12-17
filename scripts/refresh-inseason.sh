#!/usr/bin/env bash
# refresh-inseason.sh — the weekly in-season data refresh.
#
# THE SPLIT REFRESH CADENCE
# -------------------------
# Anything that SCORES is frozen. Anything that is CONTEXT may refresh.
#
#   FROZEN   grading/data/player_metrics_2025.json
#            Feeds four scored inputs: hvt_pg (Naked RB gate), usable_rate
#            (Advance Rate Layer), spike_rate + nuclear_rate (Ceiling Shape
#            Layer). Refreshing it weekly would move every grade for reasons
#            unrelated to the roster, make the grade-history panel and share
#            links incomparable, and invalidate every calibration on file.
#            It stays at 2025-final for the whole season. Guard 15 enforces this.
#
#   WEEKLY   grading/data/snap_trajectory_2026.json   <- role CHANGE, rank 1
#            grading/data/qb_profile_2026.json        <- QB volume, r=0.815
#            grading/data/gamelogs_2026.json          <- per-week output, card only
#            Both are context-only: they reach the AI prompt and the player
#            card, never analyzeRoster or analyzeRedraft.
#
#   LIVE     grading/data/status_2026.json            <- availability + depth chart
#            The only step here that works BEFORE Week 1, because its source is
#            not an nflverse season release. It is context-only AND does not
#            render or reach the prompt yet (approved Sep 1 2026: watch the feed
#            for a week first). Guard 26 holds both promises.
#
#   ANNUAL   efficiency, motion, airyards, sos. Efficiency is the least
#            predictive layer in the app (RB yds/carry r=0.02), motion's FTN
#            source lags by more than a week, and sos is schedule-static. None
#            of them earn a weekly download.
#
# The prior season is never overwritten. The card and the prompt show BOTH —
# "38% in 2025, 61% through W7" says more than either number alone, and a layer
# that silently swaps vintage underneath the reader is the stale-data trap in a
# new costume.
#
# TWO CADENCES, BECAUSE ONLY HALF OF THIS EXPIRES
# ------------------------------------------------
# Steps 1-5 read nflverse SEASON RELEASES, which publish after games are played
# and do not change again until the next Monday night. Re-fetching them on a
# Saturday is pure waste.
#
# Steps 6-7 are LIVE third-party snapshots and both move all week:
#   status      Friday practice designations, IR moves, depth-chart changes
#   gameenv     betting lines move continuously; projections follow the news
#
# So --live-only runs 6 and 7 alone. That is the late-week pass.
#
# ⛔ NO SCHEDULED JOB CAN CAPTURE FINAL INACTIVES. Those land 90 minutes before
# kickoff, and a run that opens a pull request cannot be merged into a live page
# in that window. The late-week pass exists to catch FRIDAY'S OFFICIAL PRACTICE
# REPORT — the single largest information event of the week — not the last word.
#
# USAGE
#   bash scripts/refresh-inseason.sh [season]                # all eight steps
#   bash scripts/refresh-inseason.sh [season] --live-only    # steps 7-8 only
#
# Then re-run the guards and commit:
#   npm test && git add grading/data && git commit
#
# Until Week 1 the releases 404 and the committed placeholders stay in place,
# which is correct rather than a failure — every consumer degrades to
# 2025-only behaviour while `players` is empty.

set -uo pipefail
SEASON="2026"
LIVE_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --live-only) LIVE_ONLY=1 ;;
    -*) echo "refresh-inseason: unknown flag $arg" >&2; exit 2 ;;
    *)  SEASON="$arg" ;;
  esac
done
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

BASE="https://github.com/nflverse/nflverse-data/releases/download"
fetch() { # url dest — returns non-zero on a 404 rather than writing a stub
  local code
  code=$(curl -sSL --max-time 180 -w "%{http_code}" -o "$2" "$1") || return 1
  [ "$code" = "200" ] || { echo "  HTTP $code — not published yet"; return 1; }
}

echo "In-season refresh · season $SEASON"
echo

fail=0
got_any=0

if [ "$LIVE_ONLY" = "1" ]; then
  echo "Live-only pass: steps 1-6 skipped (nflverse season releases do not"
  echo "change between Monday night and the weekend). Refreshing 7-8 only."
  echo
else
  echo "1/9  snap trajectory (role change)"
  # NOTE the release tags: snap_counts, but stats_player (NOT player_stats).
  if fetch "$BASE/snap_counts/snap_counts_$SEASON.csv.gz" "$TMP/snaps.csv.gz"; then
    got_any=1
    python3 "$ROOT/scripts/build-snap-trajectory.py" "$TMP/snaps.csv.gz" \
      "$ROOT/grading/data/snap_trajectory_$SEASON.json" "$SEASON" || fail=1
    # SAME DOWNLOAD, SECOND BUILDER - and it was missing entirely until Sep 22
    # 2026. snap_current is what scout.mjs's ROOM block reads, and THE ROOM is
    # check 1 of the seven ("who else is in the room"). Nothing refreshed it, so
    # it sat at whatever week someone last built by hand: it claimed
    # weeks_covered 2 while holding ONE game, because it was built on a Saturday.
    # A check running on stale data is worse than no check - it reads as
    # verified.
    # ⚠️ Unlike the trajectory above, this one is useful from Week 1: it needs no
    # split-half, so it reports while role CHANGE is still empty.
    python3 "$ROOT/scripts/build-snap-current.py" "$TMP/snaps.csv.gz" \
      "$ROOT/grading/data/player_ids.json" \
      "$ROOT/grading/data/snap_current_$SEASON.json" "$SEASON" || fail=1
  else
    echo "  skipped — placeholder left untouched"; fail=1
  fi
  echo

  # ONE DOWNLOAD, THREE BUILDERS. The QB profile, the game logs and the volume
  # twin all read the same weekly stats file, so the second and third layers cost
  # a parse each and no extra network.
  echo "2/9  QB volume profile"
  if fetch "$BASE/stats_player/stats_player_week_$SEASON.csv" "$TMP/week.csv"; then
    got_any=1
    python3 "$ROOT/scripts/build-qb-profile.py" "$TMP/week.csv" \
      "$ROOT/grading/data/qb_profile_$SEASON.json" "$SEASON" || fail=1
    echo
    echo "3/9  game logs (reusing the same download)"
    python3 "$ROOT/scripts/build-gamelogs.py" "$TMP/week.csv" \
      "$ROOT/grading/data/gamelogs_$SEASON.json" "$SEASON" || fail=1
    echo
    # THE CONTEXT TWIN OF THE FROZEN SCORED FILE. player_metrics_2025.json feeds
    # four scored inputs and stays frozen all season, which means the anchors it
    # carries (targets/gm 0.77, air yards share 0.78, target share 0.73) describe
    # LAST season for the whole of this one. This is the same measurements on the
    # current season, context only. Both vintages render; neither replaces the
    # other.
    # The PRIOR season is passed in so each player's current figures can be
    # set against his own, and so the bar that decides whether a gap is large
    # can be derived from the observed spread rather than typed in.
    #
    # ⛔ IT IS A VOLUME FILE BUILT BY THIS SAME SCRIPT, NEVER
    # player_metrics_2025.json. That file divides a traded player's full-season
    # targets by ONE team's totals, so diffing against it invents a role change
    # for every mid-season mover - the exact population this comparison is for.
    # A delta between two numbers computed differently measures the method.
    #
    # ⚠️ The prior is a CLOSED season and never changes, so it is committed and
    # not refetched here. Rebuild it only if the builder's own maths changes,
    # and rebuild BOTH sides together when you do.
    volume_prior="$ROOT/grading/data/volume_$((SEASON - 1)).json"
    [ -f "$volume_prior" ] || volume_prior=""
    echo "4/9  current-season volume (reusing the same download)"
    python3 "$ROOT/scripts/build-volume-current.py" "$TMP/week.csv" \
      "$ROOT/grading/data/volume_$SEASON.json" "$SEASON" "$volume_prior" || fail=1

    # ⛔⛔ STEP 5 IS THE ONLY SCORED ONE IN THIS SCRIPT. Every other layer here is
    # context; this one feeds the matchup pills and therefore the grade.
    # Derived ANALYST-REFERENCE.md §2b: FPA through week N predicts the rest of
    # that season far better than the prior season predicts anything — WR inverts
    # outright, r=-0.073 across seasons against 0.531 after three weeks within one.
    # ⚠️ It goes live on its own when weeks_covered clears each position’s gate.
    # Nothing here or in App.jsx has to be changed when that happens.
    echo "5/9  live FPA by position (reusing the same download)"
    python3 "$ROOT/scripts/build-fpa-current.py" "$TMP/week.csv" \
      "$ROOT/grading/data/fpa_$SEASON.json" "$SEASON" || fail=1
  else
    echo "  skipped — placeholder left untouched"; fail=1
    echo
    echo "3/9  game logs (reusing the same download)"
    echo "  skipped — the weekly stats file is unavailable"
    echo
    echo "5/9  live FPA by position (reusing the same download)"
    echo "  skipped — the weekly stats file is unavailable"
    echo
    echo "4/9  current-season volume (reusing the same download)"
    echo "  skipped — the weekly stats file is unavailable"
  fi
  echo
  # STEP 5 IS THE ONLY ONE THAT NEEDS ITS OWN LARGE DOWNLOAD (~19MB by December).
  # It is worth it: play-by-play is the only free source for pass rate over
  # expected, neutral-script pace and the defensive pass/rush EPA split, all
  # three of which CLAUDE.md Section 4 has specified since July with no data
  # behind them. It sits INSIDE the full-pass branch because it is an nflverse
  # season release and does not change between Monday night and the weekend.
  echo "6/9  team trends and red zone: pass rate, pace, defensive funnel, red-zone trips"
  if fetch "$BASE/pbp/play_by_play_$SEASON.csv.gz" "$TMP/pbp.csv.gz"; then
    got_any=1
    python3 "$ROOT/scripts/build-teamtrends.py" --pbp "$TMP/pbp.csv.gz" \
      --season "$SEASON" --out "$ROOT/grading/data/teamtrends_$SEASON.json" || fail=1
    # Red-zone shares, team red-zone trips a game (app list row 22) and the
    # goal-line split in shared backfields (row 23), from the SAME pbp file.
    # Added Dec 16 2026: until then this builder ran by hand for 2025 only, so
    # the card's red-zone section showed last season in December. It needs the
    # weekly stats file from step 3 for display names; without it, skip.
    if [ -s "$TMP/week.csv" ]; then
      python3 "$ROOT/scripts/build-redzone.py" "$TMP/pbp.csv.gz" "$TMP/week.csv" \
        "$ROOT/grading/data/redzone_$SEASON.json" "$SEASON" || fail=1
    else
      echo "  red zone skipped - no weekly stats file"; fail=1
    fi
  else
    echo "  skipped - placeholder left untouched"; fail=1
  fi
  echo
  # ⚠️ ITS OWN DOWNLOAD, and it is NOT an nflverse release. Expected points
  # lives in ffverse/ffopportunity - there is no ff_opportunity tag in
  # nflverse-data, which CLAUDE.md asserted for a month before it was checked.
  # It publishes plain CSV beside the parquet, so this is stdlib only.
  #
  # ⛔ IT SITS IN THE FULL PASS, NOT THE LIVE ONE. Expected points is computed
  # from plays that have been played; it does not move between Monday night and
  # Saturday the way a betting line or a practice report does.
  echo "7/9  expected fantasy points (own download, ffverse)"
  if curl -sSL --fail --max-time 180 -o "$TMP/ep.csv" \
       "https://github.com/ffverse/ffopportunity/releases/download/latest-data/ep_weekly_$SEASON.csv"; then
    python3 "$ROOT/scripts/build-expected-points.py" "$TMP/ep.csv" \
      "$ROOT/grading/data/expected_$SEASON.json" "$SEASON" || fail=1
    got_any=1
  else
    echo "     not published yet for $SEASON - leaving the committed file alone"
  fi
  echo

  # 7b. YAHOO PLAYER IDS (public DynastyProcess crosswalk, not the Yahoo API).
  # Display only: the card links each player to his own Yahoo page. Weekly so
  # ids for new players land as the crosswalk adds them.
  echo "7b/9 Yahoo player ids (DynastyProcess crosswalk, display only)"
  if curl -sSL --fail --max-time 120 -o "$TMP/db_playerids.csv" \
       "https://github.com/dynastyprocess/data/raw/master/files/db_playerids.csv"; then
    python3 "$ROOT/scripts/build-yahoo-ids.py" "$TMP/db_playerids.csv" \
      "$ROOT/grading/data/yahoo_ids_$SEASON.json" || fail=1
  else
    echo "     crosswalk unreachable - leaving the committed file alone"
  fi

fi

# STEP 6 IS THE ODD ONE OUT AND THE COMMENT IS THE POINT.
# It cannot reuse a download above: those are nflverse SEASON RELEASES and this
# is a third-party live snapshot on a different host. It is also the only step
# that returns data before Week 1, which is exactly why it exists - the
# hand-written notes are at their most wrong in the weeks the nflverse releases
# do not publish.
#
# The 14.6MB raw payload is written to $TMP and dies with the trap. Only the
# ~200KB extract reaches grading/data/. NEVER commit the raw dump.
echo "8/9  availability + depth chart (Sleeper, live - works pre-season)"
if fetch "https://api.sleeper.app/v1/players/nfl" "$TMP/sleeper.json"; then
  python3 "$ROOT/scripts/build-status.py" "$TMP/sleeper.json" \
    "$ROOT/grading/data/status_$SEASON.json" "$SEASON" && got_any=1 || fail=1
else
  echo "  skipped - Sleeper unreachable; placeholder left untouched"
  echo "  (third-party and unversioned by design - see build-status.py)"
  fail=1
fi
echo

# STEP 7 IS THE SECOND ODD ONE OUT, FOR THE SAME REASON AS STEP 6: a live
# third-party snapshot rather than an nflverse season release. It is also the
# only step whose data EXPIRES. Lines move all week, so fetched_at is the
# vintage and a Tuesday pull is stale by Sunday. That is recorded in the file's
# own _meta.caveats and printed on the page.
#
# THE WEEK COMES FROM ESPN, NOT FROM DATE MATH. A bare scoreboard call reports
# week.number for the current week, so there is no season-start constant to
# drift and no off-by-one after a bye or a flexed game.
#
# curl does every fetch here on purpose. Measured Sep 12 2026: in the cloud
# sandbox curl returns 200 for this endpoint on every URL form while python
# urllib returns 403 through the egress proxy. build-gameenv.py is a PURE PARSE
# for that reason - see its header.
echo "9/9  game environment + weekly projections (live - expires, see _meta)"
ESPN="https://site.api.espn.com/apis/site/v2/sports/football/nfl"
if fetch "$ESPN/scoreboard" "$TMP/cur.json"; then
  WEEK=$(python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print((d.get('week') or {}).get('number') or 0)" "$TMP/cur.json" 2>/dev/null || echo 0)
else
  WEEK=0
fi
if [ "${WEEK:-0}" -ge 1 ] && [ "${WEEK:-0}" -le 18 ]; then
  mkdir -p "$TMP/sum"
  fetch "$ESPN/scoreboard?seasontype=2&week=$WEEK&dates=$SEASON" "$TMP/sb.json" || true
  # ESPN's "current week" stays on the week that just ENDED until it rolls over
  # mid-week. A finished game carries NO odds, so a Tuesday refresh was writing
  # 16 unpriced games over 16 priced ones and silently deleting the only
  # forward-looking input the app has. If every game in this week is final,
  # the useful week is the NEXT one. Guard 34 fails on a 0-priced file, which
  # is how this was caught; this stops it happening in the first place.
  if [ -s "$TMP/sb.json" ] && python3 -c "
import json,sys
ev=json.load(open(sys.argv[1])).get('events',[])
st=[e.get('competitions',[{}])[0].get('status',{}).get('type',{}).get('state') for e in ev]
sys.exit(0 if ev and all(x=='post' for x in st) else 1)" "$TMP/sb.json"; then
    echo "  week $WEEK is already final - advancing to $((WEEK + 1))"
    WEEK=$((WEEK + 1))
    fetch "$ESPN/scoreboard?seasontype=2&week=$WEEK&dates=$SEASON" "$TMP/sb.json" || true
  fi
  echo "  current week: $WEEK"
  fetch "https://api.sleeper.app/projections/nfl/$SEASON/$WEEK?season_type=regular&position[]=QB&position[]=RB&position[]=WR&position[]=TE&order_by=ppr"     "$TMP/proj.json" || true
  if [ -s "$TMP/sb.json" ]; then
    for id in $(python3 -c "import json;print(' '.join(str(e.get('id')) for e in json.load(open('$TMP/sb.json')).get('events',[]) if e.get('id')))" 2>/dev/null); do
      fetch "$ESPN/summary?event=$id" "$TMP/sum/$id.json" >/dev/null 2>&1 || true
    done
  fi
  python3 "$ROOT/scripts/build-gameenv.py" --season "$SEASON" --week "$WEEK" \
    --scoreboard "$TMP/sb.json" --summaries "$TMP/sum" --projections "$TMP/proj.json" \
    --out "$ROOT/grading/data/gameenv_$SEASON.json" && got_any=1 || fail=1
else
  echo "  skipped - no current NFL week (out of season, or ESPN unreachable)"
  echo "  placeholder left untouched; the app renders no game block"
fi
echo

if [ "$fail" = "0" ]; then
  echo "Done. Run: npm test   then commit grading/data/"
elif [ "$got_any" = "1" ]; then
  # Partial is the NORMAL pre-season outcome now that step 5 exists: Sleeper
  # returns, the season releases 404. Reporting that as "nothing refreshed"
  # would be a false negative, and a script that lies about its own result is
  # how a stale layer survives a refresh nobody doubted.
  echo "Partly refreshed. Some layers updated; others are not published yet."
  echo "Run: npm test   then commit grading/data/"
else
  echo "Nothing refreshed (season not started, or a release is unavailable)."
  echo "The committed placeholders are unchanged and the app behaves as 2025-only."
fi
exit 0
