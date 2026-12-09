// The system pickers behind the startup card's "Import game files": the
// engine asks (util::folder_picker → ohos/lib_main/src/import.rs), this opens
// DocumentViewPicker and hands back the picked path; the copy itself runs in
// the engine. The player's own Red Alert 2 / Yuri's Revenge files only; no
// game data ships with the app.
import { fileUri, picker } from "@kit.CoreFileKit";
import { common } from "@kit.AbilityKit";
import { hilog } from "@kit.PerformanceAnalysisKit";
import { HudNative } from "../hud/HudNative";

const DOMAIN = 0x5241;
const TAG = "VERA20k-Import";

function pathOf(uri: string): string {
  try {
    return new fileUri.FileUri(uri).path;
  } catch (error) {
    return "";
  }
}

async function pick(context: common.Context, kind: number): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  if (kind === 1) {
    options.selectMode = picker.DocumentSelectMode.FOLDER;
  } else {
    options.fileSuffixFilters = ["ZIP|.zip,.ZIP"];
  }
  const picked = await new picker.DocumentViewPicker(context).select(options);
  return picked.length > 0 ? pathOf(picked[0]) : "";
}

export class ImportPicker {
  private timer: number = -1;
  private busy: boolean = false;

  start(context: common.Context): void {
    this.stop();
    this.timer = setInterval(() => {
      if (this.busy) {
        return;
      }
      const kind = HudNative.pickerRequest();
      if (kind === 0) {
        return;
      }
      this.busy = true;
      pick(context, kind)
        .then((path: string) => {
          hilog.info(DOMAIN, TAG, "picked %{public}s", path.length > 0 ? path : "(cancelled)");
          HudNative.pickerResult(path);
        })
        .catch((error: Error) => {
          hilog.error(DOMAIN, TAG, "picker failed: %{public}s", String(error));
          HudNative.pickerResult("");
        })
        .finally(() => {
          this.busy = false;
        });
    }, 250);
  }

  stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }
}
