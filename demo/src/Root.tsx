import { Composition } from "remotion";
import { Reel, REEL_FRAMES, FPS } from "./Reel";

// One timeline, two framings: 16:9 for the README and GitHub, 1:1 for the LinkedIn feed.
export const Root = () => (
  <>
    <Composition id="Reel16x9" component={Reel} durationInFrames={REEL_FRAMES} fps={FPS} width={1920} height={1080}
      defaultProps={{ square: false }} />
    <Composition id="Reel1x1" component={Reel} durationInFrames={REEL_FRAMES} fps={FPS} width={1080} height={1080}
      defaultProps={{ square: true }} />
  </>
);
