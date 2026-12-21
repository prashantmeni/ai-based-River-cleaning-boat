import { useState } from "react";
import {
  HelpCircle,
  Link2,
  MonitorSmartphone,
  RotateCcw,
  Route,
  Save,
  Sliders,
  Square,
  Wifi,
} from "lucide-react";
import { Panel } from "../components/ui/Panel";
import { StatusPill } from "../components/ui/StatusPill";
import { useSettings } from "../state/SettingsContext";
import { useTelemetry } from "../state/TelemetryContext";
import { useBoat } from "../state/useBoat";
import { useDemo } from "../state/DemoContext";
import { DEMO_SCENARIOS } from "../state/demoEngine";
import { useToast } from "../components/ui/Toast";
import { ConfirmButton } from "../components/ui/Toast";
import { connectionManager } from "../services/communication";
import { DEFAULT_SETTINGS } from "../lib/settings";

export function SettingsPage() {
  const { settings, update, reset } = useSettings();
  const { csv } = useTelemetry();
  const { conn } = useBoat();
  const { active: demoActive, scenario, startDemo, stopDemo } = useDemo();
  const { show } = useToast();

  /* --- Connection endpoint (local state + save, like wsUrl) --- */
  const [wsUrl, setWsUrl] = useState(settings.wsUrl);
  const [dirtyWs, setDirtyWs] = useState(false);

  const saveWs = () => {
    const v = wsUrl.trim();
    if (!/^wss?:\/\/.+/i.test(v)) {
      show("Invalid WebSocket URL", "crit", "Must start with ws:// or wss://");
      return;
    }
    update({ wsUrl: v });
    setDirtyWs(false);
    if (!demoActive) {
      connectionManager.disconnect();
      connectionManager.connect(v);
    }
    show("Endpoint saved", "ok", v);
  };

  /* --- Camera stream URL (local state + save) --- */
  const [camUrl, setCamUrl] = useState(settings.cameraStreamUrl);
  const [dirtyCam, setDirtyCam] = useState(false);

  const saveCam = () => {
    update({ cameraStreamUrl: camUrl.trim() });
    setDirtyCam(false);
    show("Camera stream URL saved", "ok");
  };

  /* --- Manual controls (local state + save) --- */
  const [manualPwm, setManualPwm] = useState(settings.manualPwm);
  const [commandDurationMs, setCommandDurationMs] = useState(
    settings.commandDurationMs,
  );
  const [dirtyManual, setDirtyManual] = useState(false);

  const saveManual = () => {
    update({ manualPwm, commandDurationMs });
    setDirtyManual(false);
    show("Manual control defaults saved", "ok");
  };

  return (
    <div className="space-y-4">
      <header className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-bold">System Settings</h1>
          <p className="text-xs text-t-secondary">
            Connection, camera, controls and data — stored in this browser
            (localStorage)
          </p>
        </div>
        <StatusPill
          tone={
            conn.status === "online"
              ? "ok"
              : conn.status === "demo"
                ? "demo"
                : conn.status === "stale"
                  ? "warn"
                  : "crit"
          }
          label={`LINK ${conn.status.toUpperCase()}`}
        />
      </header>

      {/* ========================================================================
       *  COLUMN 1 — CONNECTION & CAMERA
       * ======================================================================== */}
      <div className="grid gap-4 lg:grid-cols-2">
        {/* Connection */}
        <Panel
          title="Connection"
          subtitle="Cloud MQTT or direct WebSocket to the boat"
          actions={
            <StatusPill
              tone={demoActive ? "demo" : "info"}
              label={demoActive ? "DEMO ACTIVE" : "LIVE"}
            />
          }
        >
          <label className="block text-[11px] font-medium uppercase tracking-wider text-t-secondary">
            Endpoint
          </label>
          <div className="mt-1 flex gap-2">
            <input
              type="text"
              value={wsUrl}
              onChange={(e) => {
                setWsUrl(e.target.value);
                setDirtyWs(true);
              }}
              className="flex-1 rounded-lg border border-t-border bg-elevated px-3 py-2 font-mono text-xs text-t-primary focus:border-secondary focus:outline-none"
              placeholder="ws://192.168.4.1:81"
              spellCheck={false}
            />
            <button
              type="button"
              className="btn-primary text-xs"
              disabled={!dirtyWs}
              onClick={saveWs}
            >
              <Save className="h-3.5 w-3.5" /> Save
            </button>
          </div>
          <p className="mt-1 text-[11px] text-t-secondary">
            Current:{" "}
            <span className="font-mono">{conn.url || settings.wsUrl}</span>
          </p>

          <div className="mt-3 rounded-lg border border-t-border bg-elevated p-3 text-[11px] leading-relaxed text-t-secondary">
            <Wifi className="mr-1 inline h-3.5 w-3.5 text-secondary" aria-hidden />
            <b className="text-t-primary">Two ways to connect:</b>
            <ul className="mt-1 list-inside list-disc space-y-1">
              <li>
                <b className="text-t-primary">Direct Wi-Fi (no internet):</b>{" "}
                <span className="font-mono text-t-primary">
                  ws://192.168.4.1:81
                </span>{" "}
                — join the <span className="font-mono">RiverClean-Boat</span>
                Wi-Fi (password in firmware <span className="font-mono">boat_config.h</span>).
                Internet is NOT available while connected to the boat AP.
              </li>
              <li>
                <b className="text-t-primary">Cloud MQTT (internet):</b>{" "}
                <span className="font-mono text-t-primary">
                  wss://broker.hivemq.com:8884/mqtt
                </span>{" "}
                — works from anywhere; the boat needs a router link too.
              </li>
            </ul>
            Any endpoint containing{" "}
            <span className="font-mono">/mqtt</span> is treated as a broker;
            every other <span className="font-mono">ws://</span> endpoint is a
            direct gateway.
          </div>

          <div className="mt-3 flex gap-2">
            <button
              type="button"
              className="btn-secondary text-xs"
              disabled={demoActive}
              onClick={() => {
                connectionManager.disconnect();
                connectionManager.connect(wsUrl); /* use edited value */
                show("Reconnecting…", "info");
              }}
            >
              <Link2 className="h-3.5 w-3.5" /> Reconnect now
            </button>
            <button
              type="button"
              className="btn-secondary text-xs"
              disabled={demoActive}
              onClick={() => {
                connectionManager.disconnect();
                show("Disconnected", "warn", "Press reconnect when ready.");
              }}
            >
              Disconnect
            </button>
          </div>
        </Panel>

        {/* Camera & stream */}
        <Panel title="Camera & stream" subtitle="ESP32-CAM MJPEG video">
          <label className="block text-[11px] font-medium uppercase tracking-wider text-t-secondary">
            CAM stream URL
          </label>
          <div className="mt-1 flex gap-2">
            <input
              type="text"
              value={camUrl}
              onChange={(e) => {
                setCamUrl(e.target.value);
                setDirtyCam(true);
              }}
              className="flex-1 rounded-lg border border-t-border bg-elevated px-3 py-2 font-mono text-xs text-t-primary focus:border-secondary focus:outline-none"
              placeholder="http://192.168.4.2:8080/stream"
              spellCheck={false}
            />
            <button
              type="button"
              className="btn-secondary text-xs"
              disabled={!dirtyCam}
              onClick={saveCam}
            >
              <Save className="h-3.5 w-3.5" /> Save
            </button>
            <button
              type="button"
              className="btn-secondary text-xs"
              onClick={() => {
                setCamUrl("");
                setDirtyCam(true);
                saveCam();
              }}
            >
              Clear
            </button>
          </div>
          <p className="mt-1 text-[11px] text-t-secondary">
            Enter <span className="font-mono">http://&lt;cam-ip&gt;:8080/stream</span>
            (the CAM's IP prints on its serial console). Leave blank for
            detection-only mode — no video is streamed.
          </p>
          <label className="mt-3 flex items-center gap-2 text-xs text-t-secondary">
            <input
              type="checkbox"
              checked={settings.mapEnabled}
              onChange={(e) => update({ mapEnabled: e.target.checked })}
              className="accent-accent"
            />
            Show satellite map (Overview)
          </label>
        </Panel>
      </div>

      {/* ========================================================================
       *  COLUMN 2 — MANUAL CONTROLS & DATA
       * ======================================================================== */}
      <div className="grid gap-4 lg:grid-cols-2">
        {/* Manual controls */}
        <Panel title="Manual controls" subtitle="Defaults for Drive page buttons">
          <label className="block text-[11px] font-medium uppercase tracking-wider text-t-secondary">
            Throttle PWM{" "}
            <span className="font-mono text-t-primary">{manualPwm}/255</span>
          </label>
          <input
            type="range"
            min={40}
            max={255}
            value={manualPwm}
            onChange={(e) => {
              setManualPwm(Number(e.target.value));
              setDirtyManual(true);
            }}
            className="mt-1 w-full accent-accent"
          />
          <label className="mt-3 block text-[11px] font-medium uppercase tracking-wider text-t-secondary">
            Duration{" "}
            <span className="font-mono text-t-primary">
              {commandDurationMs === 0 ? "latched" : `${commandDurationMs} ms`}
            </span>
          </label>
          <input
            type="range"
            min={0}
            max={4000}
            step={100}
            value={commandDurationMs}
            onChange={(e) => {
              setCommandDurationMs(Number(e.target.value));
              setDirtyManual(true);
            }}
            className="mt-1 w-full accent-accent"
          />
          <div className="mt-2 flex items-center gap-2 text-[11px] text-t-secondary">
            <Sliders className="h-3.5 w-3.5" aria-hidden />
            0 ms = latched until STOP (auto-expires via safety timeout)
          </div>
          <div className="mt-3 flex gap-2">
            <button
              type="button"
              className="btn-primary text-xs"
              disabled={!dirtyManual}
              onClick={saveManual}
            >
              <Save className="h-3.5 w-3.5" /> Save
            </button>
          </div>
        </Panel>

        {/* Data & CSV */}
        <Panel title="Data & reset">
          <label className="flex items-center justify-between rounded-lg border border-t-border bg-elevated px-3 py-2 text-xs">
            <span className="text-t-primary">CSV telemetry logging</span>
            <input
              type="checkbox"
              checked={csv.enabled}
              onChange={(e) => csv.setEnabled(e.target.checked)}
              className="accent-accent"
            />
          </label>
          <p className="mt-1 text-[11px] text-t-secondary">
            {csv.enabled
              ? `${csv.rowCount} rows buffered (capped 20000) — manage on Diagnostics.`
              : "Off — enable to record every sample with full timestamps."}
          </p>

          <div className="mt-3 flex items-center justify-between rounded-lg border border-warning/30 bg-warning/10 px-3 py-2 text-xs">
            <span>
              <RotateCcw className="mr-1 inline h-3.5 w-3.5" aria-hidden />
              Reset all settings to defaults
            </span>
            <ConfirmButton
              label="Reset"
              confirmLabel="Confirm reset"
              onConfirm={() => {
                reset();
                setWsUrl(DEFAULT_SETTINGS.wsUrl);
                setDirtyWs(false);
                setCamUrl("");
                setDirtyCam(false);
                setManualPwm(DEFAULT_SETTINGS.manualPwm);
                setCommandDurationMs(DEFAULT_SETTINGS.commandDurationMs);
                setDirtyManual(false);
                show("Settings reset to defaults", "info");
              }}
              className="btn-warning text-xs"
            />
          </div>

          <div className="mt-3 rounded-lg border border-t-border bg-elevated p-3 text-[11px] leading-relaxed text-t-secondary">
            <Route className="mr-1 inline h-3.5 w-3.5 text-secondary" aria-hidden />
            <MonitorSmartphone className="mr-1 inline h-3.5 w-3.5 text-secondary" aria-hidden />
            Settings never leave this device — nothing is uploaded anywhere.
          </div>
        </Panel>
      </div>

      {/* ========================================================================
       *  COLUMN 3 — SIMULATION & HELP
       * ======================================================================== */}
      <div className="grid gap-4 lg:grid-cols-2">
        {/* Simulation */}
        <Panel
          title="Simulation"
          subtitle="Demo telemetry — replaces live data until stopped"
          actions={
            <StatusPill
              tone={demoActive ? "demo" : "info"}
              label={demoActive ? "SIMULATION ON" : "LIVE DATA"}
            />
          }
        >
          <div className="grid gap-2 sm:grid-cols-3">
            {DEMO_SCENARIOS.map((s) => (
              <button
                key={s.id}
                type="button"
                className={`rounded-lg border px-3 py-2 text-left text-xs transition ${
                  demoActive && scenario === s.id
                    ? "border-accent bg-accent/10 text-t-primary"
                    : "border-t-border bg-elevated text-t-secondary hover:border-secondary"
                }`}
                title={s.blurb}
                onClick={() => {
                  startDemo(s.id);
                  show("Simulation started", "info", s.label);
                }}
              >
                <span className="block font-medium text-t-primary">{s.label}</span>
                <span className="mt-0.5 block text-[11px] leading-snug">
                  {s.blurb}
                </span>
              </button>
            ))}
          </div>
          <div className="mt-3 flex items-center justify-between gap-2">
            <p className="text-[11px] text-t-secondary">
              Demo mode fakes telemetry in the browser only — no commands are
              sent to the boat.
            </p>
            <button
              type="button"
              className="btn-secondary shrink-0 text-xs"
              disabled={!demoActive}
              onClick={() => {
                stopDemo();
                show("Back to live telemetry", "ok");
              }}
            >
              <Square className="h-3.5 w-3.5" /> Stop
            </button>
          </div>
        </Panel>

        {/* Help & troubleshooting */}
        <Panel
          title="Help & troubleshooting"
          subtitle="Common issues and first steps"
          actions={<HelpCircle className="h-4 w-4 text-secondary" aria-hidden />}
        >
          <div className="space-y-2 text-xs leading-relaxed text-t-secondary">
            <div className="flex gap-2">
              <b className="text-t-primary">Getting started:</b>
              <ol className="list-decimal list-inside space-y-1 text-[10px] text-t-secondary mt-0.5">
                <li>
                  Power both boards — main ESP32 and ESP32-CAM need their own
                  5 V supply.
                </li>
                <li>
                  Join Wi-Fi <span className="font-mono">RiverClean-Boat</span>
                  (password <span className="font-mono">riverclean2026</span>).
                </li>
                <li>
                  Open the dashboard — Overview shows{" "}
                  <b className="text-accent">LINK ONLINE</b> when telemetry
                  flows.
                </li>
                <li>
                  Use the Drive page — E-STOP is one press away.
                </li>
              </ol>
            </div>
            <div className="mt-3 space-y-1">
              <b className="text-t-primary">Common issues:</b>
              <ul className="list-disc list-inside space-y-1 text-[10px] text-t-secondary mt-0.5">
                <li>
                  <b className="text-t-primary">LINK OFFLINE:</b> rejoin
                  <span className="font-mono">RiverClean-Boat</span>, check both
                  boards are powered, then press Reconnect above.
                </li>
                <li>
                  <b className="text-t-primary">No detections:</b> point the CAM
                  at waste against water — the detector needs visible contrast.
                  Check <b className="text-t-primary">CAM LINK OK</b> on the AI
                  Camera page first.
                </li>
                <li>
                  <b className="text-t-primary">CAM LINK LOST (fault 1):</b> the
                  ESP32-CAM is unplugged or off — the main board auto-recovers
                  within 2 s.
                </li>
                <li>
                  <b className="text-t-primary">Motors do nothing:</b> clear any
                  E-STOP latch on the Drive page, remove the ENA/ENB jumpers on
                  the L298N board, and verify the motor supply.
                </li>
                <li>
                  <b className="text-t-primary">Full matrix:</b>{" "}
                  <span className="font-mono">docs/TROUBLESHOOTING.md</span>.
                </li>
              </ul>
            </div>
          </div>
        </Panel>
      </div>

      {/* ========================================================================
       *  REFERENCE — endpoint defaults (full width)
       * ======================================================================== */}
      <Panel title="Endpoint defaults" subtitle="Reference for restoring connectivity">
        <div className="grid gap-2 font-mono text-xs text-t-secondary sm:grid-cols-2 lg:grid-cols-4">
          <div className="panel-elevated p-2">
            <div>Wi-Fi SSID</div>
            <div className="text-t-primary">RiverClean-Boat</div>
          </div>
          <div className="panel-elevated p-2">
            <div>IP</div>
            <div className="text-t-primary">192.168.4.1</div>
          </div>
          <div className="panel-elevated p-2">
            <div>WebSocket</div>
            <div className="text-t-primary">ws://192.168.4.1:81</div>
          </div>
          <div className="panel-elevated p-2">
            <div>ESP-NOW channel</div>
            <div className="text-t-primary">1 (fixed)</div>
          </div>
        </div>
      </Panel>
    </div>
  );
}