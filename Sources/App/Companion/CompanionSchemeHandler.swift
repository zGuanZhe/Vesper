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
          filter: drop-shadow(0 0 8px rgba(192, 176, 255, 0.24));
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
        let idlePhase = 0;
        let idleSeconds = 0;
        let saccadeX = 0;
        let saccadeY = 0;
        let nextSaccadeAt = performance.now() + 4500;
        let lastFrameTime = performance.now();
        let nextBlinkAt = performance.now() + 2400;
        let blinkProgress = -1;
        let expResetTimer = null;
        let availableExpressions = [];
        let baseMouthForm = 0.28;

        // Restrained mood micro-posture targets reflecting Hiyori's nuanced emotional spectrum.
        let activeMood = "gentle";
        let moodResetTimer = null;
        let moodTiltCur = 0;
        let moodPitchCur = 0;
        let moodSmileCur = 0.30;
        let moodEyeCeilingCur = 1.0;
        let moodBrowYCur = 0;
        let moodBrowAngleCur = 0;
        let moodSquintCur = 0;

        // Subtle micro-reaction pulse (attentive / finish / wake).
        let nudgeType = null;
        let nudgeProgress = 1.0;

        const moodPresets = {
          gentle:  { expr: null,       tilt:  0.0, pitch:  0.0, smile: 0.32, eyeCeiling: 1.00, browY:  0.00, browA:  0.00, squint: 0.06 },
          happy:   { expr: "happy",    tilt: -3.2, pitch:  1.8, smile: 0.56, eyeCeiling: 0.90, browY:  0.22, browA:  0.10, squint: 0.62 },
          blush:   { expr: "blush",    tilt:  4.0, pitch: -2.6, smile: 0.42, eyeCeiling: 0.96, browY:  0.06, browA: -0.10, squint: 0.16 },
          pout:    { expr: "pout",     tilt:  5.2, pitch: -1.8, smile: -0.12, eyeCeiling: 0.94, browY: -0.10, browA: -0.38, squint: 0.12 },
          star:    { expr: "star_eye", tilt: -2.2, pitch:  2.6, smile: 0.50, eyeCeiling: 1.00, browY:  0.26, browA:  0.12, squint: 0.10 },
          curious: { expr: null,       tilt:  7.0, pitch:  1.6, smile: 0.22, eyeCeiling: 1.00, browY:  0.16, browA:  0.04, squint: 0.00 },
          shadow:  { expr: "shadow",   tilt:  0.0, pitch: -1.6, smile: 0.24, eyeCeiling: 0.92, browY: -0.14, browA: -0.06, squint: 0.00 },
          tears:   { expr: "tears",    tilt: -2.4, pitch: -3.8, smile: 0.06, eyeCeiling: 0.90, browY: -0.10, browA: -0.26, squint: 0.14 },
          sleepy:  { expr: null,       tilt:  2.8, pitch: -4.4, smile: 0.20, eyeCeiling: 0.74, browY: -0.08, browA: -0.04, squint: 0.20 }
        };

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

        // Delegate smooth FadeIn/FadeOut expression blending to pixi-live2d-display's native ExpressionManager.
        function applyNativeExpression(name) {
          if (!currentModel) return;
          try {
            const mgr = currentModel.internalModel?.motionManager?.expressionManager;
            if (!mgr) return;
            if (name && availableExpressions.includes(name)) {
              currentModel.expression(name);
            } else {
              mgr.resetExpression();
            }
          } catch (_) {}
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

          // Smooth mood micro-posture & fine facial contour interpolation.
          const preset = moodPresets[activeMood] || moodPresets.gentle;
          const moodLerp = 1 - Math.exp(-dt * 4.2);
          moodTiltCur += (preset.tilt - moodTiltCur) * moodLerp;
          moodPitchCur += (preset.pitch - moodPitchCur) * moodLerp;
          moodSmileCur += (preset.smile - moodSmileCur) * moodLerp;
          moodBrowYCur += (preset.browY - moodBrowYCur) * moodLerp;
          moodBrowAngleCur += (preset.browA - moodBrowAngleCur) * moodLerp;
          moodSquintCur += (preset.squint - moodSquintCur) * moodLerp;

          // Tiered restrained idle life (Tier 1: 0-45s calm; Tier 2: 45s-4m soft gaze drift; Tier 3: 4m+ gentle drowsy doze).
          idlePhase += dt;
          const isShadow = activeMood === "shadow";
          const isTier2Idle = !isStreaming && !isShadow && idleSeconds >= 45;
          const isTier3Idle = !isStreaming && !isShadow && idleSeconds >= 240;

          const targetEyeCeiling = isTier3Idle ? Math.min(preset.eyeCeiling, 0.75) : preset.eyeCeiling;
          moodEyeCeilingCur += (targetEyeCeiling - moodEyeCeilingCur) * (1 - Math.exp(-dt * 2.2));

          if (now >= nextSaccadeAt) {
            if (isTier2Idle) {
              saccadeX = (Math.random() - 0.5) * 0.34;
              saccadeY = (Math.random() - 0.5) * 0.20;
              nextSaccadeAt = now + 4000 + Math.random() * 4400;
            } else {
              saccadeX = 0;
              saccadeY = 0;
              nextSaccadeAt = now + 2600;
            }
          }

          let idleHeadX = 0;
          let idleHeadY = 0;
          let idleHeadZ = 0;
          if (isTier2Idle) {
            idleHeadX = Math.sin(idlePhase * 0.36) * 3.0;
            idleHeadY = Math.sin(idlePhase * 0.26 + 0.6) * 1.6 - (isTier3Idle ? 3.4 : 0.0);
            idleHeadZ = Math.sin(idlePhase * 0.29 + 1.1) * 1.9;
            // Subtle drowsy micro-nod every ~14s in Tier 3 idle (Chapter 82 sleepy touch).
            if (isTier3Idle) {
              const dozeCycle = (idlePhase % 14.0);
              if (dozeCycle < 2.2) {
                idleHeadY -= Math.sin((dozeCycle / 2.2) * Math.PI) * 3.6;
              }
            }
          }

          // Micro-reaction nod (attentive / finish / wake).
          let nudgePitch = 0;
          let nudgeTilt = 0;
          if (nudgeType && nudgeProgress < 1.0) {
            const dur = nudgeType === "wake" ? 0.55 : 0.36;
            nudgeProgress = Math.min(1.0, nudgeProgress + dt / dur);
            const env = Math.sin(nudgeProgress * Math.PI);
            if (nudgeType === "attentive") {
              nudgePitch = -3.8 * env;
            } else if (nudgeType === "finish") {
              nudgePitch = -2.8 * env;
              nudgeTilt = 2.0 * env;
            } else if (nudgeType === "wake") {
              nudgePitch = 4.2 * env;
              nudgeTilt = -2.2 * env;
            }
            if (nudgeProgress >= 1.0) {
              nudgeType = null;
            }
          }

          // Eyes lead responsively while head trails smoothly scaled by user-configurable strength.
          const eyeLerp = 1 - Math.exp(-dt * 10.5);
          const headLerp = 1 - Math.exp(-dt * 6.8);
          const targetEyeX = clamp(gazeTargetX + (isTier2Idle ? saccadeX : 0), -1.0, 1.0);
          const targetEyeY = clamp(gazeTargetY + (isTier2Idle ? saccadeY : 0), -1.0, 1.0);
          eyeCurX += (targetEyeX - eyeCurX) * eyeLerp;
          eyeCurY += (targetEyeY - eyeCurY) * eyeLerp;
          headCurX += (gazeTargetX - headCurX) * headLerp;
          headCurY += (gazeTargetY - headCurY) * headLerp;

          setParamSafe(core, "ParamEyeBallX", clamp(eyeCurX * 0.92, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamEyeBallY", clamp(eyeCurY * 0.80, -1.0, 1.0), 1.0);

          const angleX = clamp(headCurX * (26.0 * headFollowStrength) + idleHeadX, -30.0, 30.0);
          const angleY = clamp(headCurY * (20.0 * headFollowStrength) + moodPitchCur + idleHeadY + nudgePitch, -30.0, 30.0);
          const angleZ = clamp(
            headCurX * (-8.0 * headFollowStrength)
              + headCurX * headCurY * (-4.0 * headFollowStrength)
              + moodTiltCur + idleHeadZ + nudgeTilt,
            -30.0,
            30.0
          );
          setParamSafe(core, "ParamAngleX", angleX, 1.0);
          setParamSafe(core, "ParamAngleY", angleY, 1.0);
          setParamSafe(core, "ParamAngleZ", angleZ, 1.0);
          setParamSafe(core, "ParamBodyAngleX", clamp(headCurX * (7.5 * headFollowStrength) + idleHeadX * 0.25, -10.0, 10.0), 1.0);

          // Gentle natural breathing (slower when peacefully drowsy).
          breathPhase += dt * (isTier3Idle ? 1.15 : 1.55);
          const breath = (Math.sin(breathPhase) + 1) * 0.5;
          setParamSafe(core, "ParamBreath", breath, 1.0);

          // Serene soft smile baseline modulated subtly by mood and breath.
          const smileBreath = Math.sin(breathPhase * 0.5) * 0.025;
          setParamSafe(core, "ParamMouthForm", clamp(moodSmileCur + smileBreath + (baseMouthForm - 0.28), -1.0, 1.0), 1.0);

          // Delicate eyebrow & eye-smile contours (feeds into eyelash & highlight physics).
          const curiousOffset = activeMood === "curious" ? 0.14 : 0.0;
          setParamSafe(core, "ParamBrowLY", clamp(moodBrowYCur + curiousOffset, -1.0, 1.0), 0.75);
          setParamSafe(core, "ParamBrowRY", clamp(moodBrowYCur - curiousOffset * 0.5, -1.0, 1.0), 0.75);
          setParamSafe(core, "ParamBrowLAngle", clamp(moodBrowAngleCur, -1.0, 1.0), 0.75);
          setParamSafe(core, "ParamBrowRAngle", clamp(moodBrowAngleCur, -1.0, 1.0), 0.75);
          setParamSafe(core, "EyeSquintL", clamp(moodSquintCur, 0.0, 1.0), 0.7);
          setParamSafe(core, "EyeSquintR", clamp(moodSquintCur, 0.0, 1.0), 0.7);

          // Automatic natural blink (feeds into eyelash & highlight physics).
          if (blinkProgress < 0 && now >= nextBlinkAt) {
            blinkProgress = 0;
          }
          if (blinkProgress >= 0) {
            blinkProgress += dt / (isTier3Idle ? 0.28 : 0.19);
            let eyeOpen = 1.0;
            if (blinkProgress < 0.45) {
              eyeOpen = 1.0 - (blinkProgress / 0.45);
            } else if (blinkProgress < 1.0) {
              eyeOpen = (blinkProgress - 0.45) / 0.55;
            } else {
              blinkProgress = -1;
              nextBlinkAt = now + (isTier3Idle ? 4200 : 2600) + Math.random() * 3400;
              eyeOpen = 1.0;
            }
            const smoothEye = eyeOpen * eyeOpen * (3 - 2 * eyeOpen) * moodEyeCeilingCur;
            setParamSafe(core, "ParamEyeLOpen", smoothEye, 1.0);
            setParamSafe(core, "ParamEyeROpen", smoothEye, 1.0);
          } else {
            setParamSafe(core, "ParamEyeLOpen", moodEyeCeilingCur, 1.0);
            setParamSafe(core, "ParamEyeROpen", moodEyeCeilingCur, 1.0);
          }

          // Lively streaming lip-sync (feeds into cheek & highlight micro-motion via physics).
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
              app.stage.removeChild(currentModel);
              currentModel.destroy({ children: true });
              currentModel = null;
            }
            const res = await fetch(modelUrl);
            if (!res.ok) throw new Error("Model settings HTTP " + res.status);
            const modelJson = await res.json();
            availableExpressions = (modelJson?.FileReferences?.Expressions || [])
              .map(entry => entry?.Name)
              .filter(Boolean);

            const model = await PIXI.live2d.Live2DModel.from(modelUrl, {
              autoInteract: false,
              autoUpdate: true
            });
            currentModel = model;
            lastFrameTime = performance.now();
            model.internalModel.breath = null;
            model.internalModel.updateFocus = onUpdateFocus;
            app.stage.addChild(model);
            layoutModel();
            post("ready", { expressions: availableExpressions });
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
          setIdleSeconds(sec) {
            idleSeconds = Math.max(0, Number(sec) || 0);
          },
          nudge(kind = "attentive") {
            nudgeType = String(kind || "attentive");
            nudgeProgress = 0.0;
          },
          setMood(mood, durationMs = 5200) {
            if (moodResetTimer) {
              clearTimeout(moodResetTimer);
              moodResetTimer = null;
            }
            const key = moodPresets[mood] ? mood : "gentle";
            activeMood = key;
            applyNativeExpression(moodPresets[key].expr);
            if (key !== "gentle" && durationMs > 0) {
              moodResetTimer = setTimeout(() => {
                activeMood = "gentle";
                applyNativeExpression(null);
                moodResetTimer = null;
              }, durationMs);
            }
          },
          setStreaming(flag) {
            isStreaming = !!flag;
            if (!isStreaming) {
              speechEnergy = 0;
            } else {
              speechEnergy = Math.max(speechEnergy, 0.55);
              idleSeconds = 0;
            }
          },
          pulseSpeech(intensity = 0.8) {
            speechEnergy = Math.min(1.0, Math.max(speechEnergy, intensity));
            idleSeconds = 0;
          },
          setExpression(name, durationMs = 0) {
            if (expResetTimer) {
              clearTimeout(expResetTimer);
              expResetTimer = null;
            }
            applyNativeExpression(name);
            if (name && durationMs > 0) {
              expResetTimer = setTimeout(() => {
                applyNativeExpression(null);
                expResetTimer = null;
              }, durationMs);
            }
          },
          clearExpression() {
            if (expResetTimer) {
              clearTimeout(expResetTimer);
              expResetTimer = null;
            }
            activeMood = "gentle";
            applyNativeExpression(null);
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
