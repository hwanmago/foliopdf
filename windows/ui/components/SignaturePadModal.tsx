import { useEffect, useRef, useState } from "react";
import { Eraser, Trash2, X } from "lucide-react";
import { api } from "../api";
import type { SavedSignature } from "../types";

interface SignaturePadModalProps {
  onClose: () => void;
  onPlaceSignature: (pngBase64: string) => void;
}

export function SignaturePadModal({ onClose, onPlaceSignature }: SignaturePadModalProps) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const drawingRef = useRef(false);
  const [name, setName] = useState("My Signature");
  const [inkColor, setInkColor] = useState("#111827");
  const [saved, setSaved] = useState<SavedSignature[]>([]);

  const reload = async () => {
    try {
      setSaved(await api.listSignatures());
    } catch {
      setSaved([]);
    }
  };

  useEffect(() => {
    reload();
  }, []);

  const getPos = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const r = e.currentTarget.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  };

  const clearCanvas = () => {
    const ctx = canvasRef.current?.getContext("2d");
    if (ctx && canvasRef.current) {
      ctx.clearRect(0, 0, canvasRef.current.width, canvasRef.current.height);
    }
  };

  const exportB64 = (): string | null => {
    if (!canvasRef.current) return null;
    const dataUrl = canvasRef.current.toDataURL("image/png");
    return dataUrl.split(",")[1] ?? null;
  };

  const handleSaveAndPlace = async () => {
    const b64 = exportB64();
    if (!b64) return;
    try {
      await api.saveSignature(name, b64);
      onPlaceSignature(b64);
      onClose();
    } catch (err) {
      console.error(err);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <span>Signature Library</span>
          <button className="tb-btn" onClick={onClose}>
            <X size={16} />
          </button>
        </div>
        <div className="modal-body">
          <div className="field-row">
            <input
              className="text-input"
              placeholder="Signature name"
              value={name}
              onChange={(e) => setName(e.target.value)}
            />
            <input
              type="color"
              value={inkColor}
              onChange={(e) => setInkColor(e.target.value)}
              title="Ink color"
            />
            <button className="action-btn" onClick={clearCanvas}>
              <Eraser size={14} />
              <span>Clear</span>
            </button>
          </div>

          <canvas
            ref={canvasRef}
            width={512}
            height={160}
            style={{
              width: "100%",
              height: 160,
              border: "1px solid var(--border-strong)",
              borderRadius: 8,
              background: "#ffffff",
              cursor: "crosshair",
              touchAction: "none",
            }}
            onPointerDown={(e) => {
              const ctx = e.currentTarget.getContext("2d");
              if (!ctx) return;
              drawingRef.current = true;
              const p = getPos(e);
              ctx.strokeStyle = inkColor;
              ctx.lineWidth = 3;
              ctx.lineCap = "round";
              ctx.lineJoin = "round";
              ctx.beginPath();
              ctx.moveTo(p.x, p.y);
            }}
            onPointerMove={(e) => {
              if (!drawingRef.current) return;
              const ctx = e.currentTarget.getContext("2d");
              if (!ctx) return;
              const p = getPos(e);
              ctx.lineTo(p.x, p.y);
              ctx.stroke();
            }}
            onPointerUp={() => {
              drawingRef.current = false;
            }}
            onPointerLeave={() => {
              drawingRef.current = false;
            }}
          />

          <div className="section-title" style={{ marginTop: 8 }}>
            Saved Signatures ({saved.length})
          </div>
          {saved.length === 0 ? (
            <div style={{ fontSize: 12, color: "var(--text-muted)" }}>
              No saved signatures yet. Draw above and click Save &amp; Place.
            </div>
          ) : (
            <div className="asset-grid">
              {saved.map((sig) => (
                <div key={sig.id} className="asset-card">
                  {sig.pngBase64 && (
                    <div className="checkerboard" style={{ minHeight: 56, padding: 6 }}>
                      <img
                        src={`data:image/png;base64,${sig.pngBase64}`}
                        alt={sig.name}
                        style={{ maxWidth: "100%", maxHeight: 44 }}
                      />
                    </div>
                  )}
                  <div style={{ fontSize: 11, fontWeight: 500, truncate: "ellipsis" } as React.CSSProperties}>
                    {sig.name}
                  </div>
                  <div style={{ display: "flex", gap: 4 }}>
                    <button
                      className="action-btn primary"
                      style={{ flex: 1, height: 26, fontSize: 11 }}
                      onClick={() => {
                        if (sig.pngBase64) {
                          onPlaceSignature(sig.pngBase64);
                          onClose();
                        }
                      }}
                    >
                      Place
                    </button>
                    <button
                      className="action-btn danger"
                      style={{ height: 26, padding: "0 6px" }}
                      onClick={async () => {
                        await api.deleteSignature(sig.id);
                        reload();
                      }}
                    >
                      <Trash2 size={12} />
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
        <div className="modal-footer">
          <button className="action-btn" onClick={onClose}>
            Cancel
          </button>
          <button className="action-btn primary" onClick={handleSaveAndPlace}>
            Save &amp; Place
          </button>
        </div>
      </div>
    </div>
  );
}
