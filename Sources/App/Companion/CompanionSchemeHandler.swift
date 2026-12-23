import Foundation
import WebKit

/// Serves local Live2D runtime scripts, stage HTML, and unpacked Live2D model assets
/// offline to the companion WKWebView via `vesper-companion://` without opening any TCP port.
final class CompanionSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "vesper-companion"

    private let runtimeDirectory: URL
    private let modelDirectoryProvider: @Sendable () -> URL

    init(runtimeDirectory: URL, modelDirectoryProvider: @escaping @Sendable () -> URL) {
        self.runtimeDirectory = runtimeDirectory
        self.modelDirectoryProvider = modelDirectoryProvider
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let host = url.host ?? ""
        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if host == "app", rawPath == "stage.html" {
            let html = Data(Self.stageHTML.utf8)
            respond(task: urlSchemeTask, url: url, data: html, mimeType: "text/html; charset=utf-8")
            return
        }

        let baseDir: URL
        switch host {
        case "runtime":
            baseDir = runtimeDirectory
        case "model":
            baseDir = modelDirectoryProvider()
        default:
            respondNotFound(task: urlSchemeTask, url: url)
            return
        }

        guard let targetURL = safeResolve(base: baseDir, relativePath: rawPath),
              let data = try? Data(contentsOf: targetURL) else {
            respondNotFound(task: urlSchemeTask, url: url)
            return
        }

        respond(task: urlSchemeTask, url: url, data: data, mimeType: Self.mimeType(for: targetURL.pathExtension))
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Synchronous local reads complete immediately.
    }

    private func safeResolve(base: URL, relativePath: String) -> URL? {
        let decoded = relativePath.removingPercentEncoding ?? relativePath
        let candidate = base.appendingPathComponent(decoded).standardizedFileURL
        let baseStd = base.standardizedFileURL.path
        let candPath = candidate.path
        guard candPath == baseStd || candPath.hasPrefix(baseStd + "/") else {
            return nil
        }
        return candidate
    }

    private func respond(task: any WKURLSchemeTask, url: URL, data: Data, mimeType: String) {
        let headers: [String: String] = [
            "Content-Type": mimeType,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store"
        ]
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.cannotDecodeContentData))
        }
    }

    private func respondNotFound(task: any WKURLSchemeTask, url: URL) {
        let body = Data("Not Found".utf8)
        let headers: [String: String] = [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": "\(body.count)",
            "Access-Control-Allow-Origin": "*"
        ]
        if let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.fileDoesNotExist))
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "moc3", "bin": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }

    // MARK: - Embedded Self-Contained Live2D Stage

    private static let stageHTML = """
    <!doctype html>
    <html lang="zh-Hans">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1" />
      <style>
        html, body {
          margin: 0;
          padding: 0;
          width: 100%;
          height: 100%;
          overflow: hidden;
          background: transparent !important;
          user-select: none;
          -webkit-user-select: none;
        }
        canvas {
          display: block;
          width: 100%;
          height: 100%;
          background: transparent !important;
        }
      </style>
    </head>
    <body>
      <script src="vesper-companion://runtime/live2dcubismcore.min.js"></script>
      <script src="vesper-companion://runtime/pixi.min.js"></script>
      <script>window.PIXI = PIXI;</script>
      <script src="vesper-companion://runtime/cubism4.min.js"></script>
      <script>
      (() => {
        const post = (type, payload = {}) => {
          try {
            window.webkit?.messageHandlers?.vesperPet?.postMessage({ type, ...payload });
          } catch (_) {}
        };

        const app = new PIXI.Application({
          resizeTo: window,
          backgroundAlpha: 0,
          antialias: true,
          autoDensity: true,
          resolution: Math.min(window.devicePixelRatio || 2, 2),
          powerPreference: "low-power"
        });
        document.body.appendChild(app.view);

        if (PIXI.live2d && PIXI.live2d.Live2DModel) {
          PIXI.live2d.Live2DModel.registerTicker(PIXI.Ticker);
        }

        let currentModel = null;
        let gazeTargetX = 0;
        let gazeTargetY = 0;
        let eyeCurX = 0;
        let eyeCurY = 0;
        let headCurX = 0;
        let headCurY = 0;
        let verticalOffsetRatio = 0.14;
        let headFollowStrength = 0.65;
        let isStreaming = false;
        let speechEnergy = 0;
        let speechPhase = 0;
        let breathPhase = 0;
        let lastFrameTime = performance.now();
        let nextBlinkAt = performance.now() + 2400;
        let blinkProgress = -1;
        let expResetTimer = null;
        let activeExpression = null;
        let expressionMap = {};
        let baseMouthForm = 0.28;

        function layoutModel() {
          if (!currentModel) return;
          const w = window.innerWidth;
          const h = window.innerHeight;
          const bounds = currentModel.internalModel?.originalWidth
            ? { w: currentModel.internalModel.originalWidth, h: currentModel.internalModel.originalHeight }
            : { w: currentModel.width || 1000, h: currentModel.height || 1500 };

          // Bust-up close-up framing tucked cleanly into the bottom-left corner of the screen.
          const targetHeight = h * 2.55;
          const scale = Math.min((w * 3.15) / bounds.w, targetHeight / bounds.h);
          currentModel.anchor.set(0.5, 0.0);
          currentModel.scale.set(scale);
          currentModel.x = w * 0.48;
          currentModel.y = h * verticalOffsetRatio;
        }

        window.addEventListener("resize", layoutModel);

        function setParamSafe(core, id, value, weight = 1.0) {
          try {
            const idx = core.getParameterIndex(id);
            if (idx >= 0) {
              if (weight >= 0.999) {
                core.setParameterValueByIndex(idx, value);
              } else {
                const prev = core.getParameterValueByIndex(idx);
                core.setParameterValueByIndex(idx, prev + (value - prev) * weight);
              }
            }
          } catch (_) {}
        }

        function applyExpressionParams(core) {
          if (!activeExpression || !expressionMap[activeExpression]) return;
          const params = expressionMap[activeExpression];
          for (const item of params) {
            try {
              const idx = core.getParameterIndex(item.Id);
              if (idx < 0) continue;
              if (item.Blend === "Multiply") {
                core.setParameterValueByIndex(idx, core.getParameterValueByIndex(idx) * item.Value);
              } else if (item.Blend === "Overwrite") {
                core.setParameterValueByIndex(idx, item.Value);
              } else {
                const def = core.getParameterDefaultValueByIndex(idx);
                core.setParameterValueByIndex(idx, def + item.Value);
              }
            } catch (_) {}
          }
        }

        function clamp(v, lo, hi) {
          return Math.max(lo, Math.min(hi, v));
        }

        // Runs inside internalModel.updateFocus() — AFTER saveParameters() and BEFORE physics.evaluate().
        // Driving ParamAngleX/Y/Z, eyes, breath, and mouth here feeds the model's full 57-stage
        // physics rig (HeadAngleX/Y/Z, BodyAngleX/Y/Z, hair sway, eye highlights, eyelash bounce).
        function onUpdateFocus() {
          if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.coreModel) return;
          const core = currentModel.internalModel.coreModel;
          const now = performance.now();
          const dt = Math.min(Math.max((now - lastFrameTime) / 1000, 0.001), 0.05);
          lastFrameTime = now;

          // Eyes lead responsively while head trails smoothly scaled by user-configurable strength.
          const eyeLerp = 1 - Math.exp(-dt * 10.5);
          const headLerp = 1 - Math.exp(-dt * 6.8);
          eyeCurX += (gazeTargetX - eyeCurX) * eyeLerp;
          eyeCurY += (gazeTargetY - eyeCurY) * eyeLerp;
          headCurX += (gazeTargetX - headCurX) * headLerp;
          headCurY += (gazeTargetY - headCurY) * headLerp;

          setParamSafe(core, "ParamEyeBallX", clamp(eyeCurX * 0.92, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamEyeBallY", clamp(eyeCurY * 0.80, -1.0, 1.0), 1.0);

          const angleX = clamp(headCurX * (26.0 * headFollowStrength), -30.0, 30.0);
          const angleY = clamp(headCurY * (20.0 * headFollowStrength), -30.0, 30.0);
          const angleZ = clamp(headCurX * (-8.0 * headFollowStrength) + headCurX * headCurY * (-4.0 * headFollowStrength), -30.0, 30.0);
          setParamSafe(core, "ParamAngleX", angleX, 1.0);
          setParamSafe(core, "ParamAngleY", angleY, 1.0);
          setParamSafe(core, "ParamAngleZ", angleZ, 1.0);
          setParamSafe(core, "ParamBodyAngleX", clamp(headCurX * (7.5 * headFollowStrength), -10.0, 10.0), 1.0);

          // Gentle natural breathing (drives shoulder, chest, and hair micro-sway via physics)
          breathPhase += dt * 1.55;
          const breath = (Math.sin(breathPhase) + 1) * 0.5;
          setParamSafe(core, "ParamBreath", breath, 1.0);

          // Serene soft smile baseline (also drives subtle eye-smile physics)
          setParamSafe(core, "ParamMouthForm", baseMouthForm, 1.0);

          // Automatic natural blink (feeds into eyelash & highlight physics)
          if (blinkProgress < 0 && now >= nextBlinkAt) {
            blinkProgress = 0;
          }
          if (blinkProgress >= 0) {
            blinkProgress += dt / 0.19;
            let eyeOpen = 1.0;
            if (blinkProgress < 0.45) {
              eyeOpen = 1.0 - (blinkProgress / 0.45);
            } else if (blinkProgress < 1.0) {
              eyeOpen = (blinkProgress - 0.45) / 0.55;
            } else {
              blinkProgress = -1;
              nextBlinkAt = now + 2600 + Math.random() * 3400;
              eyeOpen = 1.0;
            }
            const smoothEye = eyeOpen * eyeOpen * (3 - 2 * eyeOpen);
            setParamSafe(core, "ParamEyeLOpen", smoothEye, 1.0);
            setParamSafe(core, "ParamEyeROpen", smoothEye, 1.0);
          } else {
            setParamSafe(core, "ParamEyeLOpen", 1.0, 1.0);
            setParamSafe(core, "ParamEyeROpen", 1.0, 1.0);
          }

          // Lively streaming lip-sync (feeds into cheek & highlight micro-motion via physics)
          if (isStreaming) {
            speechPhase += dt * 18.5;
            speechEnergy = Math.max(0.42, speechEnergy * Math.exp(-dt * 3.2));
            const wave = 0.18 + Math.abs(Math.sin(speechPhase)) * 0.52 + Math.abs(Math.sin(speechPhase * 1.67 + 0.8)) * 0.30;
            const mouthOpen = Math.min(0.92, wave * speechEnergy);
            setParamSafe(core, "ParamMouthOpenY", mouthOpen, 1.0);
          } else if (speechEnergy > 0.01) {
            speechEnergy *= Math.exp(-dt * 14.0);
            setParamSafe(core, "ParamMouthOpenY", Math.min(0.4, speechEnergy * 0.35), 1.0);
          } else {
            setParamSafe(core, "ParamMouthOpenY", 0.0, 1.0);
          }
        }

        function onBeforeModelUpdate() {
          if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.coreModel) return;
          const core = currentModel.internalModel.coreModel;
          // Active gentle expression overlay (blush / star_eye / tears) applied after physics.
          applyExpressionParams(core);
        }

        async function loadExpressions(modelUrl, modelJson) {
          expressionMap = {};
          const list = modelJson?.FileReferences?.Expressions || [];
          const base = modelUrl.slice(0, modelUrl.lastIndexOf("/") + 1);
          for (const entry of list) {
            try {
              const res = await fetch(base + entry.File);
              if (!res.ok) continue;
              const data = await res.json();
              if (Array.isArray(data?.Parameters)) {
                expressionMap[entry.Name] = data.Parameters;
              }
            } catch (_) {}
          }
          return Object.keys(expressionMap);
        }

        async function waitCoreReady() {
          for (let i = 0; i < 40; i++) {
            if (window.Live2DCubismCore && window.Live2DCubismCore.Moc) {
              try {
                window.Live2DCubismCore.Version.csmGetVersion();
                return true;
              } catch (_) {}
            }
            await new Promise(r => setTimeout(r, 40));
          }
          return true;
        }

        async function loadModel(modelUrl) {
          try {
            await waitCoreReady();
            if (currentModel) {
              try { currentModel.internalModel?.off?.("beforeModelUpdate", onBeforeModelUpdate); } catch (_) {}
              app.stage.removeChild(currentModel);
              currentModel.destroy({ children: true });
              currentModel = null;
            }
            const res = await fetch(modelUrl);
            if (!res.ok) throw new Error("Model settings HTTP " + res.status);
            const modelJson = await res.json();
            const expNames = await loadExpressions(modelUrl, modelJson);

            const model = await PIXI.live2d.Live2DModel.from(modelUrl, {
              autoInteract: false,
              autoUpdate: true
            });
            currentModel = model;
            lastFrameTime = performance.now();
            model.internalModel.breath = null;
            model.internalModel.updateFocus = onUpdateFocus;
            model.internalModel.on("beforeModelUpdate", onBeforeModelUpdate);
            app.stage.addChild(model);
            layoutModel();
            post("ready", { expressions: expNames });
          } catch (err) {
            post("error", { message: String(err && err.message ? err.message : err) });
          }
        }

        window.vesperPet = {
          loadModel,
          setGaze(nx, ny) {
            gazeTargetX = Math.max(-1, Math.min(1, nx));
            gazeTargetY = Math.max(-1, Math.min(1, ny));
          },
          setStreaming(flag) {
            isStreaming = !!flag;
            if (!isStreaming) {
              speechEnergy = 0;
            } else {
              speechEnergy = Math.max(speechEnergy, 0.55);
            }
          },
          pulseSpeech(intensity = 0.8) {
            speechEnergy = Math.min(1.0, Math.max(speechEnergy, intensity));
          },
          setExpression(name, durationMs = 0) {
            if (expResetTimer) {
              clearTimeout(expResetTimer);
              expResetTimer = null;
            }
            if (!name || !expressionMap[name]) {
              activeExpression = null;
              return;
            }
            activeExpression = name;
            if (durationMs > 0) {
              expResetTimer = setTimeout(() => {
                activeExpression = null;
                expResetTimer = null;
              }, durationMs);
            }
          },
          clearExpression() {
            if (expResetTimer) {
              clearTimeout(expResetTimer);
              expResetTimer = null;
            }
            activeExpression = null;
          },
          setMouthForm(val) {
            baseMouthForm = Math.max(-1, Math.min(1, Number(val) || 0));
          },
          setVerticalOffset(ratio) {
            verticalOffsetRatio = Math.max(0.0, Math.min(0.40, Number(ratio) || 0));
            layoutModel();
          },
          setHeadFollowStrength(strength) {
            headFollowStrength = Math.max(0.0, Math.min(1.5, Number(strength) || 0));
          }
        };

        post("booted", {});
      })();
      </script>
    </body>
    </html>
    """
}
