# Before Dailies goes public

Dailies is meant for anyone to use. These are the things to finish **before posting the link publicly** (outside friend groups). Saved 2026-12-17.

Already done (Dec 17): **security pass**. Game links must be real https links (no script links), streaks and streak freezes are worked out by the server when a score is posted, seasons can only be saved after the week ends and only league members can be winners. Tested by pretending to be a logged-in player and trying to cheat: all blocked.

Also done: **privacy**. Players can only see themselves and people who share a league with them. Leagues, members and seasons are only visible to that league's members. Anyone with an invite code can look up just that league (name, games, player count) to join it. These rules are enforced by the database (`schema.sql`, "Privacy" section), not just the site.

## To do before going public

1. **Password-reset emails (must do).** Supabase's built-in email is for testing only: it sends just a few emails an hour and mostly only to the project's own team. Real players won't get their reset emails.
   - Fix: sign up for a free email service (for example Resend), then in Supabase go to Authentication → Emails → SMTP Settings and paste in its details. About 10 minutes.
   - Also worth turning back on at the same time: **Confirm email** (Authentication → Sign In / Providers), so people can't sign up with fake addresses.

2. **Lock finished weeks on the server (should do).** Right now the first league member's browser to open the site after a week ends saves that week's results. Someone technical could save a fake result first.
   - Fix: a scheduled Supabase job (pg_cron, free) that saves every finished week each Monday, and remove the ability for players to save weeks themselves.

3. **Spam and moderation (should do).** Anyone can sign up, name a league anything, and comment.
   - Fix: sign-up rate limits (Authentication → Rate Limits) and a captcha on sign-up; a "report" option for league names and comments; a simple way for us to remove them.

4. **Hats and presents are honor system (nice to fix).** Someone technical could give themselves hats. Cosmetic only. (Streaks and freezes are already checked by the server.)

5. **Supabase free plan (know this).** A free project pauses after about a week with no activity. Daily players keep it awake. It stays free until well into the thousands of players. Check usage in the Supabase dashboard before any big launch.

## Also check on launch day
- Test sign-up, password reset and joining a league on a real iPhone and Android phone.
- Re-read the privacy text on the How it works page.
- Make sure the "13 or older" note and the game-maker disclaimer are still there.

## Tracking how it's going
- `stats.sql` in this folder is a one-click scorecard (players, active players, days played, most-played games). Paste it into the Supabase SQL Editor every Friday.
