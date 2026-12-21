import { useEffect, useRef, useState, useCallback } from "react";

interface MjpegViewerProps {
  url: string;
  width: number;
  height: number;
  /** Latest detection from telemetry (center_x in -500..+500 relative to image center) */
  detection: boolean;
  classId: number;
  confidence: number;
  centerX: number;
}

/**
 * MJPEG viewer that parses multipart/x-mixed-replace streams and renders
 * each JPEG frame to a canvas with an optional detection overlay.
 *
 * The ESP32-CAM serves MJPEG at port 8080 with boundary-separated JPEG frames.
 * Browsers don't natively render MJPEG in  tags, so we fetch the stream,
 * parse JPEG SOI/EOI markers, and draw frames to a canvas.
 */
export function MjpegViewer({
  url,
  width,
  height,
  detection,
  classId,
  confidence,
  centerX,
}: MjpegViewerProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const ctxRef = useRef<CanvasRenderingContext2D | null>(null);
  const imgRef = useRef<HTMLImageElement | null>(null);
  const abortRef = useRef<AbortController | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [frameCount, setFrameCount] = useState(0);

  const drawOverlay = useCallback(() => {
    const ctx = ctxRef.current;
    const canvas = canvasRef.current;
    if (!ctx || !canvas || !detection) return;

    const w = canvas.width;
    const h = canvas.height;

    // Map center_x (-500..+500) to canvas X (0..w)
    // center_x = 0 means image center, -500 = far left, +500 = far right
    const cx = ((centerX + 500) / 1000) * w;

    // Box size based on confidence
    const boxSize = Math.min(w, h) * 0.15 + (confidence / 100) * 0.1 * Math.min(w, h);
    const half = boxSize / 2;

    const label = classLabel(classId);

    ctx.save();

    // Draw bounding box
    ctx.strokeStyle = "#19C7A1";
    ctx.lineWidth = 3;
    ctx.setLineDash([8, 4]);
    ctx.strokeRect(cx - half, h / 2 - half, boxSize, boxSize);
    ctx.setLineDash([]);

    // Draw crosshair at detection center
    ctx.beginPath();
    ctx.moveTo(cx - half, h / 2);
    ctx.lineTo(cx + half, h / 2);
    ctx.moveTo(cx, h / 2 - half);
    ctx.lineTo(cx, h / 2 + half);
    ctx.stroke();

    // Draw label background
    ctx.fillStyle = "rgba(0, 0, 0, 0.7)";
    const labelText = `${label} ${confidence}%`;
    const labelWidth = ctx.measureText(labelText).width + 12;
    const labelHeight = 22;
    const labelX = Math.max(5, Math.min(w - labelWidth, cx - labelWidth / 2));
    const labelY = h / 2 - half - labelHeight - 6;
    ctx.fillRect(labelX, Math.max(0, labelY), labelWidth, labelHeight);

    // Draw label text
    ctx.fillStyle = "#19C7A1";
    ctx.font = "bold 12px monospace";
    ctx.fillText(labelText, labelX + 6, labelY + labelHeight - 4);

    // Draw distance indicator
    const distText = `Offset: ${centerX > 0 ? "R" : centerX < 0 ? "L" : "C"} ${Math.abs(centerX)}/500`;
    ctx.fillStyle = "#38BDF8";
    ctx.font = "11px monospace";
    ctx.fillText(distText, labelX + 6, Math.min(h - 6, labelY + labelHeight + 14));

    ctx.restore();
  }, [detection, classId, confidence, centerX]);

  const renderFrame = useCallback(
    (frameBytes: Uint8Array) => {
      const canvas = canvasRef.current;
      const ctx = ctxRef.current;
      const img = imgRef.current;
      if (!canvas || !ctx || !img) return;

      // Create object URL from JPEG bytes
      const blob = new Blob([frameBytes as unknown as BlobPart], {
        type: "image/jpeg",
      });
      const objectUrl = URL.createObjectURL(blob);

      img.onload = () => {
        // Clear canvas
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        // Draw frame
        ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
        // Draw detection overlay
        drawOverlay();
        // Revoke object URL
        URL.revokeObjectURL(objectUrl);
        setFrameCount((n) => n + 1);
      };
      img.onerror = () => {
        URL.revokeObjectURL(objectUrl);
      };
      img.src = objectUrl;
    },
    [drawOverlay]
  );

  const startStream = useCallback(() => {
    if (!url) return;
    abortRef.current = new AbortController();

    fetch(url, { signal: abortRef.current.signal })
      .then((response) => {
        if (!response.ok || !response.body) {
          throw new Error(`HTTP ${response.status}`);
        }
        const reader = response.body.getReader();
        // Buffer for accumulating stream bytes
        let buffer = new Uint8Array(0) as Uint8Array<ArrayBufferLike>;
        const SOI = 0xff;
        const SOI2 = 0xd8;
        const EOI = 0xff;
        const EOI2 = 0xd9;

        const findMarkers = (data: Uint8Array<ArrayBufferLike>): { start: number; end: number } | null => {
          let soi = -1;
          for (let i = 0; i < data.length - 1; i++) {
            if (data[i] === SOI && data[i + 1] === SOI2) {
              soi = i;
              break;
            }
          }
          if (soi < 0) return null;

          let eoi = -1;
          for (let i = soi + 2; i < data.length - 1; i++) {
            if (data[i] === EOI && data[i + 1] === EOI2) {
              eoi = i + 1;
              break;
            }
          }
          if (eoi < 0) return null;

          return { start: soi, end: eoi };
        };

        const processBuffer = (buf: Uint8Array<ArrayBufferLike>): Uint8Array<ArrayBufferLike> => {
          let remaining = buf;
          while (true) {
            const markers = findMarkers(remaining);
            if (!markers) break;
            const frame = remaining.slice(markers.start, markers.end + 1);
            renderFrame(frame);
            remaining = remaining.slice(markers.end + 1);
          }
          return remaining;
        };

        const read = () => {
          reader
            .read()
            .then(({ done, value }) => {
              if (done) return;
              const chunk = value!;
              // Append chunk to buffer
              const combined = new Uint8Array(
                buffer.length + chunk.length
              ) as unknown as Uint8Array;
              combined.set(buffer);
              combined.set(chunk, buffer.length);
              buffer = processBuffer(combined) as unknown as Uint8Array;
              return read();
            })
            .catch((err) => {
              if (err.name !== "AbortError") {
                setError(err.message);
              }
            });
        };
        read();
      })
      .catch((err) => {
        if (err.name !== "AbortError") {
          setError(err.message);
        }
      });
  }, [url, renderFrame]);

  const stopStream = useCallback(() => {
    if (abortRef.current) {
      abortRef.current.abort();
      abortRef.current = null;
    }
  }, []);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    ctxRef.current = canvas.getContext("2d");
    if (!ctxRef.current) return;

    canvas.width = width;
    canvas.height = height;

    imgRef.current = new Image();

    if (url) {
      startStream();
    }

    return () => {
      stopStream();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [url]);

  useEffect(() => {
    drawOverlay();
  }, [drawOverlay]);

  if (error) {
    return (
      <div className="relative w-full aspect-video bg-black rounded-lg border border-t-border overflow-hidden">
        <div className="absolute inset-0 flex flex-col items-center justify-center bg-black/80">
          <span className="text-red-500 mb-2">⚠️ {error}</span>
          <button
            type="button"
            className="btn-secondary text-xs"
            onClick={() => {
              setError(null);
              startStream();
            }}
          >
            Retry
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="relative w-full aspect-video bg-black rounded-lg border border-t-border overflow-hidden">
      <canvas
        ref={canvasRef}
        className="w-full h-full block"
        style={{ display: "block" }}
      />
      <div className="absolute top-3 left-3 flex flex-col gap-1 pointer-events-none">
        <span
          className={`text-xs font-mono px-2 py-1 rounded ${
            detection
              ? "bg-green-500/20 text-green-400 border border-green-400/50"
              : "bg-gray-700/50 text-gray-400"
          }`}
        >
          {detection ? "TARGET LOCKED" : "SCANNING"}
        </span>
        <span className="text-xs font-mono px-2 py-1 bg-gray-800/80 text-gray-300 rounded">
          Frames: {frameCount}
        </span>
      </div>
    </div>
  );
}

function classLabel(classId: number): string {
  return {
    1: "Plastic Bottle",
    2: "Plastic Bag",
    3: "General Debris",
  }[classId] ?? "Unknown";
}