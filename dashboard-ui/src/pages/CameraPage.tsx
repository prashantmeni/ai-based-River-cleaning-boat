import { Flashlight, FlashlightOff, Wifi } from "lucide-react";
import { Panel } from "../components/ui/Panel";
import { StatusPill } from "../components/ui/StatusPill";
import { Metric } from "../components/ui/Metric";
import { MjpegViewer } from "../components/ui/MjpegViewer";
import { useBoat } from "../state/useBoat";
import { classLabel, DIAG_CMD } from "../services/communication";
import { formatClockTime } from "../lib/format";
import { Crosshair } from "../components/ui/Crosshair";
import { useSettings } from "../state/SettingsContext";
import { useTelemetry } from "../state/TelemetryContext";
import { useState } from "react";

export function CameraPage() {
  const { t, conn, demo, snapshot } = useBoat();
  const { settings } = useSettings();
  const { send } = useTelemetry();

  const quality = demo ? "demo" : conn.status === "online" ? "live" : "stale";
  const events = snapshot.detections;

  const [flashOn, setFlashOn] = useState(false);

  const toggleFlash = async (on: boolean) => {
    const r = await send({
      cmd: DIAG_CMD.CAM_FLASH,
      value: on ? 1 : 0,
    });
    if (r.ok) {
      setFlashOn(on);
    }
  };

  const hasStream = settings.cameraStreamUrl.length > 0;

  return (
    <div className="space-y-4">
      <header className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-lg font-bold">AI Camera</h1>
          <p className="text-xs text-t-secondary">
            On-device waste detection, live MJPEG stream and link health
          </p>
        </div>
        <div className="flex items-center gap-2">
          <StatusPill
            tone={t?.detection ? "ok" : "idle"}
            label={t?.detection ? "TARGET LOCK" : "SCANNING"}
            pulse={t?.detection}
          />
          <StatusPill
            tone={t?.comms_ok ? (demo ? "demo" : "ok") : "crit"}
            label={
              demo
                ? "SIMULATION"
                : t
                  ? t.comms_ok
                    ? "CAM LINK OK"
                    : "CAM LINK LOST"
                  : "NO LINK DATA"
            }
          />
        </div>
      </header>

      <div className="grid gap-4 lg:grid-cols-3">
        <Panel
          title="Camera stream"
          subtitle={
            hasStream
              ? "Live MJPEG from ESP32-CAM (" + settings.cameraStreamUrl + ")"
              : "No stream URL configured — detection only"
          }
          className="lg:col-span-2"
          bodyClassName="p-0"
        >
          <div className="relative w-full aspect-video bg-black rounded-lg border border-t-border overflow-hidden">
            {hasStream ? (
              <MjpegViewer
                url={settings.cameraStreamUrl}
                width={640}
                height={480}
                detection={t?.detection ?? false}
                classId={t?.class_id ?? 0}
                confidence={t?.confidence ?? 0}
                centerX={t?.center_x ?? 0}
              />
            ) : (
              <div className="flex flex-col items-center justify-center h-full bg-black/60 rounded-lg border border-t-border text-center p-6">
                <Crosshair className="mx-auto h-8 w-8 text-accent/50" aria-hidden />
                <p className="text-sm font-medium text-t-secondary">
                  No live video stream configured
                </p>
                <p className="text-xs text-t-secondary">
                  Enter the ESP32-CAM MJPEG stream URL in Settings → Camera &
                  stream (e.g.
                  <span className="font-mono">http://192.168.4.2:8080/stream</span>).
                  The CAM hosts the stream on port 8080 when connected to
                  Wi-Fi.
                </p>
              </div>
            )}
            {hasStream && (
              <div className="absolute top-3 right-3 flex gap-1">
                <button
                  type="button"
                  className={`rounded-lg px-2 py-1 text-xs transition ${
                    flashOn
                      ? "bg-amber-100 border-amber-400 text-amber-900"
                      : "bg-black/60 border-t-border text-t-secondary hover:bg-black/80"
                  }`}
                  onClick={() => toggleFlash(false)}
                  title="Flash OFF"
                >
                  <FlashlightOff className="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  className={`rounded-lg px-2 py-1 text-xs transition ${
                    flashOn
                      ? "bg-amber-100 border-amber-400 text-amber-900"
                      : "bg-black/60 border-t-border text-t-secondary hover:bg-black/80"
                  }`}
                  onClick={() => toggleFlash(true)}
                  title="Flash ON"
                >
                  <Flashlight className="h-3.5 w-3.5" />
                </button>
              </div>
            )}
            {t?.detection && (
              <div
                className="absolute bottom-3 left-3 flex flex-col gap-1 pointer-events-none"
              >
                <span
                  className="text-xs font-mono px-2 py-1 rounded bg-green-500/20 text-green-400 border border-green-400/50"
                >
                  {classLabel(t.class_id)} {t.confidence}%
                </span>
                <span
                  className="text-xs font-mono px-2 py-1 bg-blue-500/20 text-blue-400 border border-blue-400/50"
                >
                  Offset X: {t.center_x}/500
                </span>
              </div>
            )}
          </div>
        </Panel>

        <div className="space-y-4">
          <Panel title="Link health" subtitle="ESP-NOW radio to camera module">
            <div className="grid grid-cols-2 gap-3">
              <Metric
                label="Comms"
                value={t ? (t.comms_ok ? "OK" : "LOST") : "—"}
                quality={quality}
                tone={t && !t.comms_ok ? "crit" : "ok"}
                sub="Frames < 2 s"
              />
              <Metric
                label="RX frames"
                value={t?.rx_bytes ?? "—"}
                quality={quality}
                sub="Cumulative bytes"
              />
            </div>
            <div className="mt-3 flex items-start gap-2 rounded-lg border border-t-border bg-elevated p-2 text-[11px] text-t-secondary">
              <Wifi className="mt-0.5 h-3.5 w-3.5 shrink-0 text-secondary" aria-hidden />
              <span>
                Link runs on Wi-Fi channel 1 with sleep disabled. Diagnostics
                counters live on the Diagnostics page.
              </span>
            </div>
          </Panel>

          <Panel title="Flash control" subtitle="ESP32-CAM onboard LED (GPIO 4)">
            <div className="flex items-center gap-3">
              <button
                type="button"
                className={`flex-1 py-2 rounded-lg border text-xs transition ${
                  flashOn
                    ? "bg-amber-100 border-amber-400 text-amber-900"
                    : "bg-elevated border-t-border text-t-secondary hover:bg-elevated/80"
                }`}
                onClick={() => toggleFlash(false)}
                disabled={!hasStream}
              >
                <FlashlightOff className="h-3.5 w-3.5 mr-1.5" /> Flash OFF
              </button>
              <button
                type="button"
                className={`flex-1 py-2 rounded-lg border text-xs transition ${
                  flashOn
                    ? "bg-amber-100 border-amber-400 text-amber-900"
                    : "bg-elevated border-t-border text-t-secondary hover:bg-elevated/80"
                }`}
                onClick={() => toggleFlash(true)}
                disabled={!hasStream}
              >
                <Flashlight className="h-3.5 w-3.5 mr-1.5" /> Flash ON
              </button>
            </div>
            {hasStream ? (
              <p className="mt-1 text-[11px] text-t-secondary">
                Toggles the CAM flash via ESP-NOW DIAG_CMD_CAM_FLASH (cmd 9).
              </p>
            ) : (
              <p className="mt-1 text-[11px] text-t-secondary text-warning">
                Configure a stream URL to enable flash control.
              </p>
            )}
          </Panel>
        </div>
      </div>

      {/* Waste Detected section — current AI detection from ESP32-CAM */}
      <Panel
        title="Waste Detected"
        subtitle="Live inference output from the ESP32-CAM"
        actions={
          <StatusPill
            tone={t?.detection ? "ok" : "idle"}
            label={t?.detection ? "LOCK" : "SCANNING"}
          />
        }
      >
        <div className="grid gap-4 lg:grid-cols-3">
          <div className="lg:col-span-2">
            {t?.detection ? (
              <div className="space-y-3">
                <div className="flex flex-wrap items-end justify-between gap-3">
                  <div>
                    <div className="text-2xl font-bold text-accent">
                      {classLabel(t.class_id)}
                    </div>
                    <div className="text-xs text-t-secondary">
                      class_id {t.class_id} · centre x = {t.center_x} / 96
                    </div>
                  </div>
                  <div className="text-right">
                    <div className="font-mono text-3xl font-bold">
                      {t.confidence}
                      <span className="text-lg text-t-secondary">%</span>
                    </div>
                    <div className="text-xs text-t-secondary">confidence</div>
                  </div>
                </div>
                <div className="h-2.5 overflow-hidden rounded-full bg-elevated">
                  <div
                    className="h-full rounded-full bg-accent transition-all"
                    style={{ width: `${Math.max(0, Math.min(100, t.confidence))}%` }}
                  />
                </div>
              </div>
            ) : (
              <div className="flex h-24 flex-col items-center justify-center gap-1 text-center">
                <span className="text-sm font-medium text-t-primary">
                  No active detection
                </span>
                <p className="max-w-md text-xs text-t-secondary">
                  {demo
                    ? "Simulation is between targets — advance the mission through SEARCH to generate detections."
                    : "The camera reports no-object frames while idle or searching. Detection activates when debris is found."}
                </p>
              </div>
            )}
          </div>
          <div className="grid grid-cols-2 gap-3">
            <Metric
              label="Detections"
              value={events.length}
              quality={quality}
              sub="This session"
            />
            <Metric
              label="Center X"
              value={t?.detection ? t.center_x : "—"}
              quality={quality}
              sub="Pixels 0–96"
            />
          </div>
        </div>
      </Panel>

      {/* Waste Collected section — collection counts verified in bin */}
      <Panel
        title="Waste Collected"
        subtitle="Items successfully scooped into the bin (verified via bin level change)"
        actions={
          <StatusPill
            tone={(t?.collection_count ?? 0) > 0 ? "ok" : "idle"}
            label={(t?.collection_count ?? 0) > 0 ? "ITEMS COLLECTED" : "NONE"}
          />
        }
      >
        <div className="grid gap-4 lg:grid-cols-3">
          <div className="grid grid-cols-2 gap-3">
            <Metric
              label="Plastic Bottles"
              value={t?.bottle_count ?? 0}
              quality={quality}
              sub="class_id 1"
            />
            <Metric
              label="Plastic Bags"
              value={t?.bag_count ?? 0}
              quality={quality}
              sub="class_id 2"
            />
            <Metric
              label="General Debris"
              value={t?.debris_count ?? 0}
              quality={quality}
              sub="class_id 3"
            />
            <Metric
              label="Total Collections"
              value={t?.collection_count ?? 0}
              quality={quality}
              sub="Verified items"
            />
          </div>
          <div className="lg:col-span-1">
            <div className="space-y-3">
              <div className="flex items-center justify-between">
                <span className="text-xs text-t-secondary">Bin Level</span>
                <span className="font-mono text-t-primary">
                  {t?.left_cm !== undefined && t?.left_cm > 0
                    ? t.left_cm.toFixed(1) + " cm"
                    : "—"}
                </span>
              </div>
              <div className="h-2.5 overflow-hidden rounded-full bg-elevated">
                <div
                  className="h-full rounded-full bg-accent transition-all"
                  style={{
                    width: `${Math.max(0, Math.min(100, ((30 - (t?.left_cm ?? 30)) / 30) * 100))}%`,
                  }}
                />
              </div>
              <p className="text-[10px] text-t-secondary">
                {t?.left_cm !== undefined && t?.left_cm > 0 && t?.left_cm < 7.5
                  ? "Bin full — empty required"
                  : "Bin level normal"}
              </p>
            </div>
          </div>
        </div>
      </Panel>

      <div className="mt-4 border-t border-t-border pt-3">
        <div className="mb-2 flex items-center gap-1.5 text-[11px] uppercase tracking-wider text-t-secondary">
          <Crosshair className="h-3.5 w-3.5" aria-hidden /> Recent events
        </div>
        {events.length === 0 ? (
          <p className="text-xs text-t-secondary">No detection events yet.</p>
        ) : (
          <ul className="space-y-1">
            {events.slice(0, 5).map((d) => (
              <li
                key={d.at}
                className="flex items-center justify-between rounded bg-elevated/60 px-2 py-1.5 text-xs"
              >
                <span className="font-mono text-t-secondary">
                  {formatClockTime(d.at)}
                </span>
                <span className="text-t-primary">{d.label}</span>
                <span className="font-mono text-t-secondary">
                  {d.confidence}% · x={d.centerX}
                </span>
                <StatusPill
                  tone={d.source === "demo" ? "demo" : "ok"}
                  label={d.source === "demo" ? "SIM" : "LIVE"}
                />
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}