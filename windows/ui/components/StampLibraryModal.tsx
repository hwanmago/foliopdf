import { useEffect, useState } from "react";
import { open } from "@tauri-apps/plugin-dialog";
import { FolderOpen, Trash2, X } from "lucide-react";
import { api } from "../api";
import { hexToRgba, type SavedStamp, type StampShape } from "../types";

interface StampLibraryModalProps {
  onClose: () => void;
  onPlaceStamp: (pngBase64: string) => void;
}

const INK_SWATCHES = ["#d11f1f", "#991b1b", "#1d4ed8", "#111827"];

export function StampLibraryModal({ onClose, onPlaceStamp }: StampLibraryModalProps) {
  const [tab, setTab] = useState<"saved" | "create">("saved");
  const [stamps, setStamps] = useState<SavedStamp[]>([]);

  // Import state
  const [importPath, setImportPath] = useState<string | null>(null);
  const [importName, setImportName] = useState("My Stamp");
  const [removeBg, setRemoveBg] = useState(true);
  const [sensitivity, setSensitivity] = useState(0.55);
  const [importPreview, setImportPreview] = useState<string | null>(null);

  // Korean seal generator state
  const [sealText, setSealText] = useState("홍길동인");
  const [sealShape, setSealShape] = useState<StampShape>("circle");
  const [sealColor, setSealColor] = useState(INK_SWATCHES[0]);
  const [sealPreview, setSealPreview] = useState<string | null>(null);

  const reload = async () => {
    try {
      setStamps(await api.listStamps());
    } catch {
      setStamps([]);
    }
  };

  useEffect(() => {
    reload();
  }, []);

  useEffect(() => {
    if (!importPath) return;
    let active = true;
    api
      .previewRemoveBg(importPath, removeBg, sensitivity)
      .then((b64) => {
        if (active) setImportPreview(b64);
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [importPath, removeBg, sensitivity]);

  useEffect(() => {
    if (!sealText.trim()) {
      setSealPreview(null);
      return;
    }
    let active = true;
    api
      .generateKoreanStamp(sealText, sealShape, hexToRgba(sealColor))
      .then((b64) => {
        if (active) setSealPreview(b64);
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [sealText, sealShape, sealColor]);

  const handlePickStampFile = async () => {
    const selected = await open({
      multiple: false,
      filters: [{ name: "Images", extensions: ["png", "jpg", "jpeg", "bmp", "webp", "tif", "tiff"] }],
    });
    if (typeof selected === "string") {
      setImportPath(selected);
      const base = selected.split(/[\\/]/).pop()?.replace(/\.[^.]+$/, "") ?? "Stamp";
      setImportName(base);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <span>Stamp Library &amp; Seal Generator</span>
          <button className="tb-btn" onClick={onClose}>
            <X size={16} />
          </button>
        </div>

        <div className="modal-body">
          <div className="tabs">
            <button
              className={`tab-btn ${tab === "saved" ? "active" : ""}`}
              onClick={() => setTab("saved")}
            >
              Saved Stamps ({stamps.length})
            </button>
            <button
              className={`tab-btn ${tab === "create" ? "active" : ""}`}
              onClick={() => setTab("create")}
            >
              Create Korean Seal
            </button>
          </div>

          {tab === "saved" ? (
            <>
              <div className="field-row">
                <button className="action-btn" onClick={handlePickStampFile}>
                  <FolderOpen size={14} />
                  <span>Import Stamp Image…</span>
                </button>
                {importPath && (
                  <input
                    className="text-input"
                    value={importName}
                    onChange={(e) => setImportName(e.target.value)}
                    placeholder="Stamp name"
                  />
                )}
              </div>

              {importPath && (
                <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
                  <div className="field-row">
                    <label style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 12 }}>
                      <input
                        type="checkbox"
                        checked={removeBg}
                        onChange={(e) => setRemoveBg(e.target.checked)}
                      />
                      Remove white/gray paper background
                    </label>
                    {removeBg && (
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.05}
                        value={sensitivity}
                        onChange={(e) => setSensitivity(Number(e.target.value))}
                        style={{ flex: 1 }}
                      />
                    )}
                  </div>
                  <div className="checkerboard">
                    {importPreview && (
                      <img
                        src={`data:image/png;base64,${importPreview}`}
                        alt="preview"
                        style={{ maxWidth: 160, maxHeight: 160 }}
                      />
                    )}
                  </div>
                  <button
                    className="action-btn primary"
                    onClick={async () => {
                      const saved = await api.importStamp(importName, importPath, removeBg, sensitivity);
                      setImportPath(null);
                      setImportPreview(null);
                      await reload();
                      if (saved.pngBase64) {
                        onPlaceStamp(saved.pngBase64);
                        onClose();
                      }
                    }}
                  >
                    Save to Library &amp; Place
                  </button>
                </div>
              )}

              <div className="asset-grid">
                {stamps.map((s) => (
                  <div key={s.id} className="asset-card">
                    {s.pngBase64 && (
                      <div className="checkerboard" style={{ minHeight: 72, padding: 6 }}>
                        <img
                          src={`data:image/png;base64,${s.pngBase64}`}
                          alt={s.name}
                          style={{ maxWidth: 64, maxHeight: 64 }}
                        />
                      </div>
                    )}
                    <div style={{ fontSize: 11, fontWeight: 500 }}>{s.name}</div>
                    <div style={{ display: "flex", gap: 4 }}>
                      <button
                        className="action-btn primary"
                        style={{ flex: 1, height: 26, fontSize: 11 }}
                        onClick={() => {
                          if (s.pngBase64) {
                            onPlaceStamp(s.pngBase64);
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
                          await api.deleteStamp(s.id);
                          reload();
                        }}
                      >
                        <Trash2 size={12} />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            </>
          ) : (
            <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
              <div className="field-row">
                <span className="field-label">Text</span>
                <input
                  className="text-input"
                  value={sealText}
                  onChange={(e) => setSealText(e.target.value)}
                  placeholder="홍길동인"
                />
              </div>
              <div className="field-row">
                <span className="field-label">Shape</span>
                <select
                  className="select-input"
                  value={sealShape}
                  onChange={(e) => setSealShape(e.target.value as StampShape)}
                >
                  <option value="circle">Circle</option>
                  <option value="square">Square</option>
                  <option value="roundedSquare">Rounded Square</option>
                </select>
              </div>
              <div className="field-row">
                <span className="field-label">Ink</span>
                {INK_SWATCHES.map((hex) => (
                  <button
                    key={hex}
                    className={`swatch ${sealColor === hex ? "active" : ""}`}
                    style={{ background: hex }}
                    onClick={() => setSealColor(hex)}
                  />
                ))}
              </div>
              <div className="checkerboard" style={{ minHeight: 160 }}>
                {sealPreview && (
                  <img
                    src={`data:image/png;base64,${sealPreview}`}
                    alt="seal preview"
                    style={{ width: 128, height: 128 }}
                  />
                )}
              </div>
              <button
                className="action-btn primary"
                disabled={!sealText.trim()}
                onClick={async () => {
                  const saved = await api.saveGeneratedStamp(
                    sealText,
                    sealShape,
                    hexToRgba(sealColor)
                  );
                  await reload();
                  if (saved.pngBase64) {
                    onPlaceStamp(saved.pngBase64);
                    onClose();
                  }
                }}
              >
                Save Seal &amp; Place
              </button>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
