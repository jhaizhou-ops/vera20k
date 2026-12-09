// The touch overlay over the battlefield: a port of the Android activity's
// TouchHud.kt (android/vera-activity/.../TouchHud.kt) to ArkUI, speaking the
// same `touch_hud` protocol (src/touch_hud.rs, src/app/mobile_hud.rs). The
// engine still owns selection, orders and the radar; this layer only shows
// the published state and queues buttons.
import { image } from "@kit.ImageKit";
import { window } from "@kit.ArkUI";
import { HudNative } from "./HudNative";
import { AimAnchor, AimRect, aimRect, stickDirection } from "./AimLayout";

const PANEL_NONE = -1;
const PANEL_BUILD = 0;
const PANEL_ORDERS = 1;
const PANEL_TEAMS = 2;
const PANEL_UNITS = 3;
const PANEL_POWERS = 4;

const MARGIN = 6;
const ROW_H = 49;
const CAMERA = 76;

class HudPalette {
  panel: string;
  active: string;
  border: string;
  text: string;
  warning: string;

  constructor(panel: string, active: string, border: string, text: string, warning: string) {
    this.panel = panel;
    this.active = active;
    this.border = border;
    this.text = text;
    this.warning = warning;
  }
}

const ALLIED = new HudPalette("#E113242E", "#F5224F4F", "#9670A5AA", "#FFEAF5F6", "#FFFFC869");
const SOVIET = new HudPalette("#E1341719", "#F5722A26", "#96C67C76", "#FFF8EEEC", "#FFFFD06E");
const YURI = new HudPalette("#E1271834", "#F556306E", "#96AE86C6", "#FFF4EDF9", "#FFFFD06E");

function paletteFor(side: string): HudPalette {
  if (side === "soviet") {
    return SOVIET;
  }
  return side === "yuri" ? YURI : ALLIED;
}

/** One drawer row; updated in place so a queue's progress never resets a pending long press. */
@Observed
export class HudRowData {
  key: string;
  title: string = "";
  detail: string = "";
  picture: string = "";
  pixels: image.PixelMap | null = null;
  enabled: boolean = true;
  progress: number = -1;
  tap: string = "";
  hold: string = "";

  constructor(key: string) {
    this.key = key;
  }

  assign(other: HudRowData): void {
    this.title = other.title;
    this.detail = other.detail;
    this.picture = other.picture;
    this.pixels = other.pixels;
    this.enabled = other.enabled;
    this.progress = other.progress;
    this.tap = other.tap;
    this.hold = other.hold;
  }
}

function obj(value: ESObject, key: string): ESObject | null {
  const v: ESObject = value?.[key];
  return v !== null && v !== undefined && typeof v === "object" && !Array.isArray(v) ? v : null;
}

function arr(value: ESObject, key: string): ESObject[] {
  const v: ESObject = value?.[key];
  return Array.isArray(v) ? (v as ESObject[]) : [];
}

function num(value: ESObject, key: string, fallback: number = 0): number {
  const v: ESObject = value?.[key];
  return typeof v === "number" ? (v as number) : fallback;
}

function bool(value: ESObject, key: string): boolean {
  return value?.[key] === true;
}

function str(value: ESObject, key: string, fallback: string = ""): string {
  const v: ESObject = value?.[key];
  return typeof v === "string" ? (v as string) : fallback;
}

function present(value: ESObject, key: string): boolean {
  const v: ESObject = value?.[key];
  return v !== null && v !== undefined;
}

function wire(name: string, params: Record<string, Object>): string {
  const json: Record<string, Object> = { "c": name };
  Object.keys(params).forEach((key: string) => {
    json[key] = params[key];
  });
  return JSON.stringify(json);
}

@Component
struct HudRowView {
  @ObjectLink row: HudRowData;
  @Prop pal: HudPalette;
  onTap: (command: string) => void = () => {};

  build() {
    Row() {
      if (this.row.pixels !== null) {
        Image(this.row.pixels)
          .width(49)
          .height(36)
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.None)
      }
      Column() {
        Text(this.row.title)
          .fontSize(13)
          .fontColor(this.pal.text)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.row.detail.length > 0) {
          Text(this.row.detail).fontSize(11).fontColor(this.pal.warning).maxLines(1)
        }
        if (this.row.progress >= 0) {
          Progress({ value: this.row.progress, total: 100, type: ProgressType.Linear })
            .height(5)
            .width("100%")
            .color(this.pal.border.replace("#96", "#FF"))
            .backgroundColor(this.pal.active)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 5, right: 2 })
    }
    .width("100%")
    .height(ROW_H)
    .padding({ left: 5, right: 5 })
    .opacity(this.row.enabled && this.row.tap.length > 0 ? 1 : 0.55)
    .gesture(
      GestureGroup(
        GestureMode.Exclusive,
        LongPressGesture({ duration: 500 }).onAction(() => {
          if (this.row.enabled && this.row.hold.length > 0) {
            this.onTap(this.row.hold);
          }
        }),
        TapGesture().onAction(() => {
          if (this.row.enabled && this.row.tap.length > 0) {
            this.onTap(this.row.tap);
          }
        }),
      ),
    )
    .accessibilityText(this.row.detail.length > 0 ? `${this.row.title}, ${this.row.detail}` : this.row.title)
  }
}

@Component
export struct TouchHud {
  /** The page is on screen (onPageShow / onPageHide). */
  @Prop @Watch("foregroundChanged") pageShown: boolean = true;
  // Layout (vp): the overlay's size and the cutout / rounded-corner insets.
  @State w: number = 0;
  @State h: number = 0;
  @State cutL: number = 0;
  @State cutT: number = 0;
  @State cutR: number = 0;
  @State cutB: number = 0;
  // Measured control sizes.
  @State topW: number = 0;
  @State topH: number = 36;
  @State dockW: number = 0;
  @State dockH: number = 36;
  @State aimW: number = 0;
  @State aimH: number = 44;
  @State infoH: number = 0;
  @State toolsH: number = 0;
  @State toolsW: number = 0;

  // Published state.
  @State shown: boolean = false;
  @State pal: HudPalette = ALLIED;
  @State stats: string = "";
  @State lowPower: boolean = false;
  @State replay: boolean = false;
  @State observer: boolean = false;
  @State aiming: boolean = false;
  @State alert: boolean = false;
  @State supers: boolean = false;
  @State radar: number[] = [];
  @State aimAt: number[] = [];
  @State infoShown: boolean = false;
  @State infoText: string = "";
  @State infoMine: boolean = false;

  // The overlay's own choices.
  @State panel: number = PANEL_NONE;
  @State activeTab: number = 0;
  @State tabDisabled: boolean[] = [false, false, false, false];
  @State rows: HudRowData[] = [];
  @StorageLink("hudDockTop") dockTop: boolean = false;
  @State dockDragging: boolean = false;
  @State dragLeft: number = 0;
  @State dragTop: number = 0;
  @State chatOpen: boolean = false;
  @State chatLine: string = "";

  // The camera stick.
  @State stickX: number = 0;
  @State stickY: number = 0;
  @State stickHeld: boolean = false;

  private state: ESObject = null;
  private lastWire: string = "";
  private playing: boolean = false;
  private foreground: boolean = true;
  private timer: number = -1;
  private stickTimer: number = -1;
  private stickPrevious: number = 0;
  private pixelMaps: Map<string, image.PixelMap | null> = new Map();
  private waiting: Set<string> = new Set();
  private lastDrawer: string = "";
  private lastDock: string = "";
  private lastSafe: string = "";
  private drawerRect: number[] = [];
  private dockRect: number[] = [];
  private topRect: number[] = [];
  private toolsRect: number[] = [];
  private infoRect: number[] = [];
  private dockDownX: number = 0;
  private dockDownY: number = 0;

  aboutToAppear(): void {
    this.readInsets();
    HudNative.ready();
    this.poll();
  }

  aboutToDisappear(): void {
    this.setForeground(false);
    HudNative.detach();
  }

  foregroundChanged(): void {
    this.setForeground(this.pageShown);
  }

  /** The page's show / hide: polling stops in the background, as on Android. */
  setForeground(resumed: boolean): void {
    this.foreground = resumed;
    clearTimeout(this.timer);
    if (resumed) {
      this.lastWire = "";
      this.lastDrawer = "";
      this.lastDock = "";
      this.lastSafe = "";
      this.poll();
    } else {
      this.shown = false;
      this.releaseStick();
      this.chatOpen = false;
    }
  }

  private wide(): boolean {
    return Math.min(this.w, this.h) >= 600;
  }

  private readInsets(): void {
    try {
      const context = this.getUIContext();
      const win = window.findWindow(context.getWindowName());
      const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const left = context.px2vp(cutout.leftRect.width);
      const top = context.px2vp(cutout.topRect.height);
      const right = context.px2vp(cutout.rightRect.width);
      const bottom = context.px2vp(cutout.bottomRect.height);
      // Rounded corners: keep the controls a little inside the curve.
      const corner = 8;
      this.cutL = Math.max(left, corner);
      this.cutR = Math.max(right, corner);
      this.cutT = this.wide() ? Math.max(top, corner) : top;
      this.cutB = this.wide() ? Math.max(bottom, corner) : bottom;
    } catch (error) {
      this.cutL = 8;
      this.cutR = 8;
    }
  }

  private poll(): void {
    if (!this.foreground) {
      return;
    }
    const wireText = HudNative.state();
    if (wireText !== this.lastWire) {
      this.lastWire = wireText;
      try {
        this.state = wireText.length === 0 ? null : JSON.parse(wireText);
      } catch (error) {
        this.state = null;
      }
      const nowPlaying = num(this.state, "v") === 1 && bool(this.state, "inGame");
      if (this.playing && !nowPlaying) {
        this.resetMatch();
      }
      this.playing = nowPlaying;
      this.render();
    } else if (this.waiting.size > 0 && (this.panel === PANEL_BUILD || this.panel === PANEL_POWERS)) {
      this.renderPanel();
    }
    const delay = this.playing && present(this.state, "aim") ? 33 : this.playing ? 100 : 250;
    this.timer = setTimeout(() => this.poll(), delay);
  }

  private command(name: string, params: Record<string, Object> = {}): void {
    if (!this.foreground || !this.playing || bool(this.state, "menu")) {
      return;
    }
    HudNative.command(wire(name, params));
  }

  private send(json: string): void {
    if (!this.foreground || !this.playing || bool(this.state, "menu")) {
      return;
    }
    HudNative.command(json);
  }

  private money(amount: number): string {
    return this.t("hud_money", amount.toLocaleString());
  }

  private t(name: string, ...args: (string | number)[]): string {
    try {
      return this.getUIContext().getHostContext()!.resourceManager.getStringByNameSync(name, ...args);
    } catch (error) {
      return name;
    }
  }

  private render(): void {
    const state: ESObject = this.state;
    this.pal = paletteFor(str(state, "side", "allied"));
    const visible = this.foreground && this.playing && !bool(state, "menu");
    this.shown = visible;
    if (!visible) {
      this.dockDragging = false;
      this.releaseStick();
      return;
    }
    const power: ESObject | null = obj(state, "power");
    this.stats = power === null
      ? this.money(num(state, "credits"))
      : this.money(num(state, "credits")) + "\n" + this.t("hud_power_values", num(power, "out"), num(power, "drain"));
    this.lowPower = power !== null && bool(power, "low");
    this.replay = bool(state, "replay");
    this.observer = bool(state, "observer") || this.replay;
    this.aiming = present(state, "aim");
    if (this.observer || this.aiming) {
      this.dockDragging = false;
    }
    this.alert = present(state, "alert");
    this.supers = arr(state, "supers").length > 0;
    const radar: ESObject[] = arr(state, "radar");
    this.radar = radar.length >= 4 ? [radar[0] as number, radar[1] as number, radar[2] as number, radar[3] as number] : [];
    const aimAt: ESObject | null = obj(state, "aimAt");
    this.aimAt = aimAt === null ? [] : [num(aimAt, "x"), num(aimAt, "y"), num(aimAt, "w"), num(aimAt, "h")];
    if (this.panel !== PANEL_NONE && !this.observer && !this.aiming) {
      this.renderPanel();
    }
    this.renderInfo(this.aiming ? null : obj(state, "info"));
    this.reportAll();
  }

  private renderInfo(info: ESObject | null): void {
    this.infoShown = info !== null;
    if (info === null) {
      return;
    }
    const name = str(info, "name", str(info, "type"));
    const cost = present(info, "cost") ? " · " + this.money(num(info, "cost")) : "";
    this.infoText = name + "\n" + this.t("hud_health_values", num(info, "hp"), num(info, "max")) + cost;
    this.infoMine = bool(info, "mine");
  }

  private renderPanel(): void {
    const state: ESObject = this.state;
    if (this.panel === PANEL_BUILD) {
      const tabs: ESObject[] = arr(state, "tabs");
      this.tabDisabled = [0, 1, 2, 3].map((i: number) => i < tabs.length && bool(tabs[i], "disabled"));
    }
    let data: HudRowData[] = [];
    if (this.panel === PANEL_BUILD) {
      data = this.buildRows();
    } else if (this.panel === PANEL_ORDERS) {
      data = this.orderRows();
    } else if (this.panel === PANEL_TEAMS) {
      data = this.teamRows();
    } else if (this.panel === PANEL_UNITS) {
      data = this.unitRows();
    } else if (this.panel === PANEL_POWERS) {
      data = this.powerRows();
    }
    if (data.length === 0) {
      const empty = new HudRowData("empty");
      empty.title = this.t("hud_empty");
      empty.enabled = false;
      data = [empty];
    }
    const sameKeys = data.length === this.rows.length &&
      data.every((row: HudRowData, i: number) => row.key === this.rows[i].key);
    if (sameKeys) {
      data.forEach((row: HudRowData, i: number) => this.rows[i].assign(row));
    } else {
      this.rows = data;
    }
  }

  private picture(id: string): image.PixelMap | null {
    if (this.pixelMaps.has(id)) {
      return this.pixelMaps.get(id) ?? null;
    }
    const map = HudNative.picture(id);
    if (map === undefined) {
      this.waiting.add(id);
      return null;
    }
    this.waiting.delete(id);
    this.pixelMaps.set(id, map);
    return map;
  }

  private progress(item: ESObject): number {
    return Math.round(Math.min(100, Math.max(0, 100 * num(item, "progress"))));
  }

  private row(key: string, title: string, detail: string, tap: string, hold: string = ""): HudRowData {
    const row = new HudRowData(key);
    row.title = title;
    row.detail = detail;
    row.tap = tap;
    row.hold = hold;
    return row;
  }

  private buildRows(): HudRowData[] {
    return arr(this.state, "items")
      .filter((item: ESObject) => num(item, "tab") === this.activeTab)
      .map((item: ESObject) => {
        const id = str(item, "id");
        const count = num(item, "queued");
        const busy = bool(item, "building");
        const hold = bool(item, "hold");
        const ready = bool(item, "ready");
        const status = ready ? this.t("hud_ready") : hold ? this.t("hud_held") : this.money(num(item, "cost"));
        const row = this.row(id, str(item, "name", id), status + (count > 0 ? `  ×${count}` : ""),
          wire("cameo", { "id": id }), wire("cameo", { "id": id, "right": true }));
        row.picture = id;
        row.pixels = this.picture(id);
        row.progress = busy || hold ? this.progress(item) : -1;
        row.enabled = bool(item, "enabled") || ready || busy || hold || count > 0;
        return row;
      });
  }

  private orderRows(): HudRowData[] {
    const state: ESObject = this.state;
    const order = (id: string, label: string, lockable: boolean = false): HudRowData => {
      const lock = str(state, "orderLock") === id;
      const detail = lock ? this.t("hud_locked") : bool(state, id) ? this.t("hud_armed") : "";
      return this.row(id, this.t(label), detail, wire("order", { "order": id }),
        lockable ? wire("order", { "order": id, "lock": !lock }) : "");
    };
    const mode = (key: string): string => bool(state, key) ? this.t("hud_armed") : "";
    const rows: HudRowData[] = [
      order("attackMove", "hud_attack_move", true),
      order("forceFire", "hud_force_fire", true),
      order("stop", "hud_stop"),
      order("guard", "hud_guard"),
      order("deploy", "hud_deploy"),
      order("scatter", "hud_scatter"),
      order("follow", "hud_follow"),
      order("formation", "hud_formation"),
      this.row("repair", this.t("hud_repair"), mode("repair"), wire("repair", {})),
      this.row("sell", this.t("hud_sell"), mode("sell"), wire("sell", {})),
    ];
    const building: ESObject | null = obj(state, "building");
    if (building !== null) {
      rows.push(this.row("repairBuilding", this.t("hud_repair_selected"), "", wire("building", { "action": "repair" })));
      rows.push(this.row("sellBuilding", this.t("hud_sell_selected"), "", wire("building", { "action": "sell" })));
      if (bool(building, "factory")) {
        rows.push(this.row("primary", this.t("hud_primary"), "", wire("building", { "action": "primary" })));
      }
    }
    return rows;
  }

  private teamRows(): HudRowData[] {
    const groups: ESObject[] = arr(this.state, "groups");
    return [1, 2, 3, 4, 5].map((team: number) => {
      const size = team - 1 < groups.length ? (groups[team - 1] as number) : 0;
      return this.row(`team${team}`, this.t("hud_team_number", team), this.t("hud_team_size", size),
        wire("group", { "n": team }), wire("group", { "n": team, "assign": true }));
    });
  }

  private unitRows(): HudRowData[] {
    const selected: ESObject[] = arr(this.state, "selection").map((item: ESObject) => {
      const id = str(item, "id");
      const hp = Math.round(num(item, "hp") * 100);
      return this.row(`selected:${id}`, str(item, "name", id), this.t("hud_selection_status", num(item, "count"), hp),
        wire("selectType", { "id": id }), wire("selectAllType", { "id": id }));
    });
    const combat = (key: string, label: string): HudRowData =>
      this.row(key, this.t(label), "", key === "all" ? wire("combat", {}) : wire("combat", { "kind": key }));
    return selected.concat([
      combat("all", "hud_combatants"),
      combat("infantry", "hud_infantry"),
      combat("vehicle", "hud_vehicles"),
      combat("aircraft", "hud_aircraft"),
      this.row("deselect", this.t("hud_deselect"), "", wire("deselect", {})),
    ]);
  }

  private powerRows(): HudRowData[] {
    return arr(this.state, "supers").map((power: ESObject) => {
      const section = str(power, "section");
      const online = bool(power, "online");
      const ready = bool(power, "ready");
      const status = bool(power, "armed") ? "hud_armed" : !online ? "hud_held" : ready ? "hud_ready" : "hud_charging";
      const row = this.row(section, str(power, "name", section), this.t(status), wire("super", { "section": section }));
      row.picture = section;
      row.pixels = this.picture(section);
      row.enabled = online && ready;
      row.progress = this.progress(power);
      return row;
    });
  }

  private resetMatch(): void {
    this.dockDragging = false;
    this.releaseStick();
    this.panel = PANEL_NONE;
    this.activeTab = 0;
    this.rows = [];
    this.lastDrawer = "";
    this.lastDock = "";
    this.lastSafe = "";
    this.pixelMaps.forEach((map: image.PixelMap | null) => {
      map?.release();
    });
    this.pixelMaps.clear();
    this.waiting.clear();
    this.chatOpen = false;
  }

  private toggle(panel: number): void {
    this.panel = this.panel === panel ? PANEL_NONE : panel;
    this.render();
  }

  // ---- Geometry -----------------------------------------------------------

  private upper(): number {
    return this.cutT + MARGIN;
  }

  private lower(): number {
    return this.cutB + MARGIN;
  }

  private start(): number {
    return this.cutL + MARGIN;
  }

  private end(): number {
    return this.cutR + MARGIN;
  }

  private dockedTop(): boolean {
    return this.wide() && this.dockTop;
  }

  private topDockTop(): number {
    return Math.max(this.topH, 36) + MARGIN;
  }

  private mapTop(): number {
    const radarBottom = this.radar.length >= 4 ? Math.round((this.radar[1] + this.radar[3]) * this.h) : 108;
    return Math.min(Math.max(radarBottom + MARGIN, this.upper()), Math.max(this.upper(), this.h - this.lower() - 128));
  }

  private drawerWidth(): number {
    const preferred = Math.min(360, Math.max(228, Math.round(this.w * 0.44)));
    return Math.max(128, Math.min(this.w - this.start() - this.end() - 92, preferred));
  }

  private dockLeft(): number {
    return this.dockDragging ? this.dragLeft : this.w - this.end() - this.dockW;
  }

  private dockTopY(): number {
    if (this.dockDragging) {
      return this.dragTop;
    }
    return this.dockedTop() ? this.upper() + this.topDockTop() : this.h - this.lower() - Math.max(this.dockH, 36);
  }

  private drawerTop(): number {
    return this.dockedTop()
      ? this.upper() + this.topDockTop() + Math.max(this.dockH, 36) + MARGIN
      : this.upper() + Math.max(this.topH, 36) + MARGIN;
  }

  private drawerHeight(): number {
    const bottom = this.dockedTop() ? this.h - this.lower() : this.h - this.lower() - Math.max(this.dockH, 36) - MARGIN;
    return Math.max(58, bottom - this.drawerTop());
  }

  private drawerOpen(): boolean {
    return this.panel !== PANEL_NONE && !this.observer && !this.aiming;
  }

  private aimPosition(): number[] {
    if (this.aiming && this.aimAt.length === 4) {
      const obstacles: AimRect[] = [];
      if (this.radar.length >= 4) {
        obstacles.push(new AimRect(this.radar[0] * this.w, this.radar[1] * this.h, this.radar[2] * this.w, this.radar[3] * this.h));
      }
      for (const rect of [this.topRect, this.toolsRect, this.dockRect, this.infoRect]) {
        if (rect.length === 4) {
          obstacles.push(new AimRect(rect[0], rect[1], rect[2], rect[3]));
        }
      }
      obstacles.push(new AimRect(this.start(), this.h - this.lower() - CAMERA, CAMERA, CAMERA));
      const anchor = new AimAnchor(this.aimAt[0], this.aimAt[1], this.aimAt[2], this.aimAt[3]);
      const rect = aimRect(anchor, this.w, this.h, this.aimW, this.aimH, this.cutL, this.cutR, this.upper(), MARGIN, obstacles);
      return [rect.left, rect.top];
    }
    return [(this.w - this.aimW) / 2, this.h - this.lower() - 49 - this.aimH];
  }

  // ---- Reports to the engine (window fractions) ---------------------------

  private reportAll(): void {
    this.reportDrawer();
    this.reportDock();
    this.reportSafe();
  }

  private reportSafe(): void {
    if (!this.shown || this.w <= 0 || this.h <= 0) {
      return;
    }
    const right = this.w - this.cutR;
    const bottom = this.h - this.cutB;
    if (right <= this.cutL || bottom <= this.cutT) {
      return;
    }
    const key = `${this.cutL},${this.cutT},${right},${bottom},${this.w},${this.h}`;
    if (key === this.lastSafe) {
      return;
    }
    this.lastSafe = key;
    this.command("safe", {
      "x": this.cutL / this.w,
      "y": this.cutT / this.h,
      "w": (right - this.cutL) / this.w,
      "h": (bottom - this.cutT) / this.h,
    });
  }

  private reportDock(): void {
    if (!this.shown || this.w <= 0 || this.h <= 0 || this.dockDragging) {
      return;
    }
    const shown = !this.observer && this.dockRect.length === 4 && this.dockRect[2] > 0;
    const key = shown ? this.dockRect.join(",") + `,${this.w},${this.h}` : "-";
    if (key === this.lastDock) {
      return;
    }
    this.lastDock = key;
    if (!shown) {
      this.command("dock", { "open": false });
    } else {
      this.command("dock", {
        "open": true,
        "x": this.dockRect[0] / this.w,
        "y": this.dockRect[1] / this.h,
        "w": this.dockRect[2] / this.w,
        "h": this.dockRect[3] / this.h,
      });
    }
  }

  private reportDrawer(): void {
    if (!this.shown || this.w <= 0 || this.h <= 0) {
      return;
    }
    const open = this.drawerOpen() && this.drawerRect.length === 4 && this.drawerRect[2] > 0;
    const key = open ? this.drawerRect.join(",") + `,${this.w},${this.h}` : "-";
    if (key === this.lastDrawer) {
      return;
    }
    this.lastDrawer = key;
    if (!open) {
      this.command("drawer", { "open": false });
    } else {
      this.command("drawer", {
        "open": true,
        "x": this.drawerRect[0] / this.w,
        "y": this.drawerRect[1] / this.h,
        "w": this.drawerRect[2] / this.w,
        "h": this.drawerRect[3] / this.h,
      });
    }
  }

  private rectOf(area: Area): number[] {
    return [
      Number(area.globalPosition.x ?? 0),
      Number(area.globalPosition.y ?? 0),
      Number(area.width),
      Number(area.height),
    ];
  }

  // ---- The camera stick -------------------------------------------------

  private stickTouch(event: TouchEvent): void {
    const touch = event.touches.length > 0 ? event.touches[0] : event.changedTouches[0];
    const radius = CAMERA * 0.39;
    if (event.type === TouchType.Down) {
      this.stickHeld = true;
      this.stickPrevious = Date.now();
      clearInterval(this.stickTimer);
      this.stickTimer = setInterval(() => this.stickFrame(), 16);
    }
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      const dir = stickDirection(touch.x - CAMERA / 2, touch.y - CAMERA / 2, radius);
      this.stickX = dir[0];
      this.stickY = dir[1];
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.releaseStick();
    }
    event.stopPropagation();
  }

  private stickFrame(): void {
    if (!this.stickHeld) {
      return;
    }
    const now = Date.now();
    const dt = Math.min(48, Math.max(0, now - this.stickPrevious)) / 1000;
    this.stickPrevious = now;
    if (this.stickX !== 0 || this.stickY !== 0) {
      this.command("pan", { "dx": this.stickX * dt * 400, "dy": this.stickY * dt * 400 });
    }
  }

  private releaseStick(): void {
    clearInterval(this.stickTimer);
    this.stickTimer = -1;
    this.stickHeld = false;
    this.stickX = 0;
    this.stickY = 0;
  }

  // ---- The dock's grip (wide screens) ------------------------------------

  private canDragDock(): boolean {
    return this.wide() && !this.observer && !this.aiming && !bool(this.state, "menu");
  }

  private snapDock(y: number): void {
    this.dockTop = y < this.h / 2;
  }

  // ---- Building blocks ----------------------------------------------------

  @Builder
  label(text: string, warn: boolean) {
    Text(text)
      .fontSize(12)
      .fontColor(warn ? this.pal.warning : this.pal.text)
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .constraintSize({ minHeight: 44 })
      .backgroundColor(this.pal.panel)
      .border({ width: 1, color: this.pal.border, radius: 4 })
  }

  @Builder
  button(text: string, action: () => void, active: boolean, enabled: boolean) {
    Text(text)
      .fontSize(12)
      .fontColor(this.pal.text)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textAlign(TextAlign.Center)
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .constraintSize({ minWidth: 44, minHeight: 44 })
      .backgroundColor(active ? this.pal.active : this.pal.panel)
      .border({ width: 1, color: this.pal.border, radius: 4 })
      .opacity(enabled ? 1 : 0.4)
      .enabled(enabled)
      .onClick(() => action())
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.shown) {
        // Top right: money and power, chat, menu.
        Row() {
          this.label(this.stats, this.lowPower)
          if (!this.replay) {
            this.button(this.t("hud_chat"), () => {
              this.chatLine = "";
              this.chatOpen = true;
            }, false, true)
          }
          this.button(this.t("hud_menu"), () => {
            this.releaseStick();
            this.command("menu");
          }, false, true)
        }
        .position({ top: this.upper(), right: this.end() })
        .onAreaChange((_old: Area, area: Area) => {
          this.topW = Number(area.width);
          this.topH = Number(area.height);
          this.topRect = this.rectOf(area);
        })

        // Under the radar: base and the last alert.
        Row() {
          this.button(this.t("hud_base"), () => this.command("base"), false, true)
          if (this.alert) {
            this.button(this.t("hud_alert"), () => this.command("event"), false, true)
          }
        }
        .position({ left: this.start(), top: this.mapTop() })
        .onAreaChange((_old: Area, area: Area) => {
          this.toolsRect = this.rectOf(area);
        })

        // The category dock.
        if (!this.observer) {
          Row() {
            if (this.wide()) {
              Text("⋮⋮")
                .fontSize(12)
                .fontColor(this.pal.text)
                .opacity(0.7)
                .padding({ left: 4, right: 4 })
                .constraintSize({ minHeight: 44 })
                .backgroundColor(this.pal.panel)
                .border({ width: 1, color: this.pal.border, radius: 4 })
                .gesture(
                  GestureGroup(
                    GestureMode.Sequence,
                    LongPressGesture({ duration: 250 }).onAction((event: GestureEvent) => {
                      if (!this.canDragDock()) {
                        return;
                      }
                      this.dragLeft = this.dockLeft();
                      this.dragTop = this.dockTopY();
                      this.dockDownX = this.dragLeft;
                      this.dockDownY = this.dragTop;
                      this.dockDragging = true;
                    }),
                    PanGesture({ distance: 1 })
                      .onActionUpdate((event: GestureEvent) => {
                        if (!this.dockDragging) {
                          return;
                        }
                        this.dragLeft = Math.min(Math.max(this.dockDownX + event.offsetX, this.start()),
                          Math.max(this.start(), this.w - this.end() - this.dockW));
                        this.dragTop = Math.min(Math.max(this.dockDownY + event.offsetY, this.upper()),
                          Math.max(this.upper(), this.h - this.lower() - this.dockH));
                      })
                      .onActionEnd(() => {
                        if (this.dockDragging) {
                          this.snapDock(this.dragTop + this.dockH / 2);
                          this.dockDragging = false;
                          this.lastDock = "";
                        }
                      })
                      .onActionCancel(() => {
                        this.dockDragging = false;
                      }),
                  ),
                )
            }
            this.button(this.t("hud_build"), () => this.toggle(PANEL_BUILD), this.drawerOpen() && this.panel === PANEL_BUILD, true)
            this.button(this.t("hud_orders"), () => this.toggle(PANEL_ORDERS), this.drawerOpen() && this.panel === PANEL_ORDERS, true)
            this.button(this.t("hud_teams"), () => this.toggle(PANEL_TEAMS), this.drawerOpen() && this.panel === PANEL_TEAMS, true)
            this.button(this.t("hud_units"), () => this.toggle(PANEL_UNITS), this.drawerOpen() && this.panel === PANEL_UNITS, true)
            if (this.supers) {
              this.button(this.t("hud_powers"), () => this.toggle(PANEL_POWERS), this.drawerOpen() && this.panel === PANEL_POWERS, true)
            }
          }
          .opacity(this.dockDragging ? 0.7 : 1)
          .position({ left: this.dockLeft(), top: this.dockTopY() })
          .onAreaChange((_old: Area, area: Area) => {
            this.dockW = Number(area.width);
            this.dockH = Number(area.height);
            this.dockRect = this.rectOf(area);
            this.reportDock();
          })
        }

        // The drawer.
        if (this.drawerOpen()) {
          Column() {
            if (this.panel === PANEL_BUILD) {
              Row() {
                ForEach(["hud_structures", "hud_defences", "hud_infantry", "hud_vehicles"], (name: string, index: number) => {
                  this.button(this.t(name), () => {
                    this.activeTab = index;
                    this.command("tab", { "tab": index });
                    this.render();
                  }, index === this.activeTab, !this.tabDisabled[index])
                }, (name: string, index: number) => `${name}|${index === this.activeTab}|${this.tabDisabled[index]}|${this.pal.panel}`)
              }
              .width("100%")
              .justifyContent(FlexAlign.SpaceBetween)
            }
            List() {
              ForEach(this.rows, (row: HudRowData) => {
                ListItem() {
                  HudRowView({ row: row, pal: this.pal, onTap: (json: string) => this.send(json) })
                }
              }, (row: HudRowData) => row.key)
            }
            .layoutWeight(1)
            .width("100%")
            .edgeEffect(EdgeEffect.None)
          }
          .width(this.drawerWidth())
          .height(this.drawerHeight())
          .padding({ left: 4, right: 4, top: 3, bottom: 3 })
          .backgroundColor(this.pal.panel)
          .border({ width: 1, color: this.pal.border, radius: 4 })
          .position({ top: this.drawerTop(), right: this.end() })
          .onAreaChange((_old: Area, area: Area) => {
            this.drawerRect = this.rectOf(area);
            this.reportDrawer();
          })
        }

        // Confirm / cancel while aiming.
        if (this.aiming && !this.observer) {
          Row() {
            this.button(this.t("hud_confirm"), () => this.command("confirm"), false, true)
            this.button(this.t("hud_cancel"), () => this.command("cancelAim"), false, true)
          }
          .position({ left: this.aimPosition()[0], top: this.aimPosition()[1] })
          .onAreaChange((_old: Area, area: Area) => {
            this.aimW = Number(area.width);
            this.aimH = Number(area.height);
          })
        }

        // The long-pressed object's card.
        if (this.infoShown) {
          Column() {
            Text(this.infoText)
              .fontSize(12)
              .fontColor(this.pal.text)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            Row() {
              if (this.infoMine) {
                this.button(this.t("hud_select"), () => {
                  const info: ESObject | null = obj(this.state, "info");
                  if (info !== null) {
                    this.command("selectObject", { "id": num(info, "id") });
                  }
                }, false, true)
                this.button(this.t("hud_select_all_type"), () => {
                  const info: ESObject | null = obj(this.state, "info");
                  if (info !== null) {
                    this.command("selectAllType", { "id": str(info, "type") });
                  }
                }, false, true)
              }
              this.button(this.t("hud_close"), () => this.command("closeInfo"), false, true)
            }
          }
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(this.pal.panel)
          .border({ width: 1, color: this.pal.border, radius: 4 })
          .position({ left: this.start(), bottom: this.lower() + 80 })
          .onAreaChange((_old: Area, area: Area) => {
            this.infoRect = this.rectOf(area);
          })
        }

        // The camera stick, outside the battlefield's gestures.
        Stack() {
          Circle({ width: CAMERA * 0.94, height: CAMERA * 0.94 })
            .fill(this.pal.panel)
            .stroke(this.pal.border)
            .strokeWidth(1)
          Circle({ width: CAMERA * 0.4, height: CAMERA * 0.4 })
            .fill(this.pal.text)
            .opacity(this.stickHeld ? 0.86 : 0.5)
            .translate({ x: this.stickX * CAMERA * 0.47 * 0.62, y: this.stickY * CAMERA * 0.47 * 0.62 })
        }
        .width(CAMERA)
        .height(CAMERA)
        .position({ left: this.start(), bottom: this.lower() })
        .accessibilityText(this.t("hud_camera"))
        .onTouch((event: TouchEvent) => this.stickTouch(event))

        // Chat.
        if (this.chatOpen) {
          Row() {
            TextInput({ text: this.chatLine, placeholder: this.t("hud_chat") })
              .layoutWeight(1)
              .fontColor(this.pal.text)
              .placeholderColor(this.pal.border)
              .backgroundColor(this.pal.active)
              .enterKeyType(EnterKeyType.Send)
              .defaultFocus(true)
              .onChange((value: string) => {
                this.chatLine = value;
              })
              .onSubmit(() => {
                const line = this.chatLine.trim();
                if (line.length > 0) {
                  this.command("chat", { "text": line });
                }
                this.chatOpen = false;
              })
            this.button(this.t("hud_send"), () => {
              const line = this.chatLine.trim();
              if (line.length > 0) {
                this.command("chat", { "text": line });
              }
              this.chatOpen = false;
            }, false, true)
            this.button(this.t("hud_cancel"), () => {
              this.chatOpen = false;
            }, false, true)
          }
          .width(Math.min(480, this.w - this.start() - this.end()))
          .padding(4)
          .backgroundColor(this.pal.panel)
          .border({ width: 1, color: this.pal.border, radius: 4 })
          .position({ left: (this.w - Math.min(480, this.w - this.start() - this.end())) / 2, top: this.upper() + 52 })
        }
      }
    }
    .width("100%")
    .height("100%")
    // The overlay's empty space belongs to the battlefield below it.
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((_old: Area, area: Area) => {
      this.w = Number(area.width);
      this.h = Number(area.height);
      this.readInsets();
      this.lastSafe = "";
      this.reportAll();
    })
  }
}
