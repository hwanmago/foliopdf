import { useCallback, useState } from "react";
import { open } from "@tauri-apps/plugin-dialog";
import { api } from "../api";
import type { EditorTool, OverlayAnnotation } from "../types";

interface UseImagePlacementArgs {
  overlays: OverlayAnnotation[];
  pushUndo: () => void;
  setOverlays: React.Dispatch<React.SetStateAction<OverlayAnnotation[]>>;
  addOverlay: (payload: Omit<OverlayAnnotation, "id" | "pageIndex">) => void;
  setActiveTool: (tool: EditorTool) => void;
  setIsDirty: (dirty: boolean) => void;
  setIsBusy: (busy: boolean) => void;
  setStatusMessage: (msg: string) => void;
  setErrorMessage: (msg: string | null) => void;
}

async function measurePngAspect(base64: string): Promise<number> {
  const img = new Image();
  img.src = `data:image/png;base64,${base64}`;
  await new Promise((res) => {
    img.onload = res;
    img.onerror = res;
  });
  return img.naturalHeight > 0 ? img.naturalWidth / img.naturalHeight : 1;
}

export function useImagePlacement(args: UseImagePlacementArgs) {
  const [pendingImageB64, setPendingImageB64] = useState<string | null>(null);
  const [pendingImageWidth, setPendingImageWidth] = useState(72);

  const resizeOverlayWidth = useCallback(
    (id: string, newWidth: number) => {
      args.setIsDirty(true);
      args.setOverlays((prev) =>
        prev.map((o) => {
          if (o.id !== id) return o;
          const aspect = o.bounds.width / Math.max(1, o.bounds.height);
          const nextW = Math.max(16, Math.min(480, newWidth));
          return {
            ...o,
            bounds: { ...o.bounds, width: nextW, height: nextW / aspect },
          };
        })
      );
    },
    [args.setIsDirty, args.setOverlays]
  );

  const removeOverlayBg = useCallback(
    async (id: string) => {
      const target = args.overlays.find((o) => o.id === id);
      if (!target || !target.imagePngBase64) return;
      args.setIsBusy(true);
      try {
        const cleaned = await api.removeBgImageB64(target.imagePngBase64, 0.55);
        const aspect = await measurePngAspect(cleaned);
        args.pushUndo();
        args.setOverlays((prev) =>
          prev.map((o) =>
            o.id === id
              ? {
                  ...o,
                  imagePngBase64: cleaned,
                  bounds: { ...o.bounds, height: o.bounds.width / aspect },
                }
              : o
          )
        );
        args.setIsDirty(true);
        args.setStatusMessage("Removed light background");
      } catch (err) {
        args.setErrorMessage(String(err));
      } finally {
        args.setIsBusy(false);
      }
    },
    [args.overlays, args.pushUndo, args.setErrorMessage, args.setIsBusy, args.setIsDirty, args.setOverlays, args.setStatusMessage]
  );

  const queueImagePlacement = useCallback(
    (pngBase64: string, widthPt: number) => {
      setPendingImageB64(pngBase64);
      setPendingImageWidth(widthPt);
      args.setActiveTool("placeImage");
      args.setStatusMessage("Click anywhere on the PDF to place");
    },
    [args.setActiveTool, args.setStatusMessage]
  );

  const placePendingImage = useCallback(
    async (pdfX: number, pdfY: number, widthPt: number) => {
      if (!pendingImageB64) return;
      const aspect = await measurePngAspect(pendingImageB64);
      const h = widthPt / aspect;
      args.addOverlay({
        kind: "image",
        bounds: { x: pdfX - widthPt / 2, y: pdfY - h / 2, width: widthPt, height: h },
        color: { r: 0, g: 0, b: 0, a: 1 },
        strokeWidth: 0,
        opacity: 1,
        points: [],
        imagePngBase64: pendingImageB64,
      });
      setPendingImageB64(null);
      args.setActiveTool("select");
      args.setStatusMessage("Placed — drag corners to resize");
    },
    [args.addOverlay, args.setActiveTool, args.setStatusMessage, pendingImageB64]
  );

  const pickAndQueueImage = useCallback(async () => {
    const selected = await open({
      multiple: false,
      filters: [{ name: "Images", extensions: ["png", "jpg", "jpeg", "bmp", "webp", "tif", "tiff"] }],
    });
    if (typeof selected === "string") {
      try {
        const b64 = await api.previewRemoveBg(selected, false, 0.55);
        queueImagePlacement(b64, 120);
      } catch (err) {
        args.setErrorMessage(String(err));
      }
    }
  }, [args.setErrorMessage, queueImagePlacement]);

  return {
    pendingImageB64,
    pendingImageWidth,
    resizeOverlayWidth,
    removeOverlayBg,
    queueImagePlacement,
    placePendingImage,
    pickAndQueueImage,
  };
}
