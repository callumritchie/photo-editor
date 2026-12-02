# Assist failure modes

Found by error analysis on eval runs (and, later, your own Assist log). Each mode has a definition, examples, how often it showed up, and what was done about it. Code checks catch the ones that can be checked; see `README.md`.

## Run 1 (2026-12-02, Sonnet 5.5, 46 cases, $0.45): 41 passed

### F1. Temperature moved the wrong way to fix a cast
- **What:** asked to remove an orange cast, Claude *raises* the Temperature setting. Its explanation shows the cause: "Raised temperature to 4700 K to cool the orange cast". It's mixing up the physics (higher-Kelvin light is bluer) with the editor's slider (a higher value makes the photo warmer).
- **Examples:** d01 "this is way too orange, fix the white balance" (+955 K); c02, the coach on the same tungsten photo (+555 K) after correctly noting a "strong warm cast".
- **Not affected:** a plain "cooler" (d19, turn 1) went the right way. The flip comes with *correcting a cast*.
- **How often:** 2 of the 3 cases asking for a cooler result.
- **Fix:** a rule in the describe and coach prompts saying that Temperature is the editor's setting, that higher is warmer, and that an orange cast is fixed by lowering it.
- **Check:** `dir temperature-` (d01, d19), coach `any down temperature` (c02).

### F2. A follow-up that needs nothing new drops the earlier change
- **What:** a follow-up that adds a constraint already met comes back empty, which throws away the first answer's changes. In the app, the empty answer also replaced the suggestions on screen with a message.
- **Example:** d19 "cooler" then "keep the skin tones natural": the reply was "No people in this photo… the sliders are left as they are", with no changes, so the cooling was lost.
- **How often:** 1 of the 4 follow-up cases.
- **Fix:**
  - prompt: if a follow-up needs nothing new, repeat the previous changes; return none only when asked to undo everything;
  - app: an empty follow-up answer keeps the suggestions on screen and adds the reply to the thread.
- **Check:** `dir temperature-` on the last turn (d19).

### F3. Reframing without the word "crop" isn't treated as a crop
- **What:** with a selection, "put this in the middle of the frame" was refused ("Sliders can't move the subject; a crop would be needed"), although Claude can propose a crop.
- **Example:** s10.
- **How often:** 1 of the 3 crop cases. The two that said "crop" or "centre the crop" worked.
- **Fix:** the selection rules now say that centring, "in the middle", more room, and reframing are all crops, even without the word "crop".
- **Check:** `crop`, `crop contains`, `crop centred` (s10).

### Not a failure: k08
"Portraits with soft focus" used `subject contains person` rather than `faces > 0`. That's a reasonable reading. The case was too strict and now accepts either.

### F4. The crop helper threw away or misplaced Claude's crops
These were bugs in our own code (`check_crop` in `crates/assist/src/lib.rs`), found when run 2 made Claude crop:
- **s10:** Claude trimmed only the sides ("cropped in from the sides…"). The helper kept the preview's shape by squaring the crop up to its *longer* side, which made it the whole frame, and then dropped it as "no crop".
- **s02:** Claude proposed a 95% crop for "centre the crop on this". Nothing that large can be centred on that object, so the helper moved it back inside the frame off-centre (by 0.11).
- **Fix:** the shape now comes from the *shorter* side, grown to hold the selection with 5% room. When asked to centre, the crop shrinks until it fits centred, as long as it still holds the selection. Covered by unit tests in `crops_keep_the_shape_and_centre_on_the_selection`.

## Run 2 (after the F1–F3 prompt fixes, $0.43): 43 of 46
- Describe went to 20 of 20, so F1 and F2 are fixed there.
- The coach still raised Temperature on the orange photo (c02). A rule at the end of the prompt wasn't enough. The direction now sits next to the number Claude reads: "warm lean +52.8 (an orange cast: lower Temperature to correct it)", and the slider table says "Temperature (higher = warmer)".
- F4 showed up (s02, s10).

## Run 3 ($0.42): 46 of 46
- All checks pass.
- Total spent on the three runs: $1.30.
- Each case ran once. Claude isn't deterministic, so a single pass doesn't show the fix holds every time. When a mode matters, re-run its cases a few times: delete their cache files and run `--live --suite …`.

## Still to review with you

These code checks only cover what we thought to check. The next step is the error-discovery review: read a sample of answers (both runs plus your Assist log) and note anything that's wrong in ways no check covers, such as moves that are too large, explanations that don't match the changes, or follow-up chips that aren't useful. New modes get added here.
