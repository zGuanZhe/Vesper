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
        let audioMouthOpenY = 0;
        let audioMouthFormDelta = 0;
        let audioLipSyncUntil = 0;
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
        let baseEyeLiveliness = 1.0;

        // Smoothly interpolated mood posture + expression parameters reflecting Hiyori's full emotional range.
        // Pre-physics values drive updateFocus(); post-physics values override PhysicsSetting15 in beforeModelUpdate.
        let activeMood = "gentle";
        let moodResetTimer = null;
        let isMoodLocked = false;
        let nextAmbientMoodAt = performance.now() + 42000 + Math.random() * 28000;
        let moodCur = {
          tilt: 0, pitch: 0, yaw: 0, smile: 0.36, mouthOpen: 0,
          mouthZ: 0, mouthPress: 0, mouthFunnel: 0, cheekPuff: 0,
          eyeCeiling: 1.0, eyeOffX: 0, eyeOffY: 0,
          browLY: 0.08, browRY: 0.08, browLA: 0.05, browRA: 0.05,
          eyeSmile: 0,
          blush: 0, shadow: 0, star: 0, tears: 0
        };

        // Subtle micro-reaction pulse (attentive / finish / wake).
        let nudgeType = null;
        let nudgeProgress = 1.0;

        // Tuned against verified mesh-deforming parameters in hiyori.moc3 (including VBridger CheekPuff/MouthZ/mouthFunnel3).
        const moodPresets = {
          gentle:  { tilt:  0.0, pitch:   0.0, yaw:   0.0, smile:  0.36, mouthOpen: 0.00, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.00, cheekPuff: 0.00, eyeCeiling: 1.00, eyeOffX: 0.00, eyeOffY:  0.00, browLY:  0.08, browRY:  0.08, browLA:  0.05, browRA:  0.05, eyeSmile:  0.00, blush: 0.00, shadow: 0.00, star: 0.00, tears: 0.00 },
          happy:   { tilt: -7.5, pitch:   5.0, yaw:   0.0, smile:  1.00, mouthOpen: 0.36, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.00, cheekPuff: 0.15, eyeCeiling: 0.00, eyeOffX: 0.00, eyeOffY:  0.05, browLY:  0.72, browRY:  0.72, browLA:  0.45, browRA:  0.45, eyeSmile:  1.00, blush: 0.48, shadow: 0.00, star: 0.00, tears: 0.00 },
          blush:   { tilt:  9.0, pitch:  -5.5, yaw:   6.0, smile:  0.50, mouthOpen: 0.04, mouthZ: -0.22, mouthPress:  0.35, mouthFunnel: 0.20, cheekPuff: 0.18, eyeCeiling: 0.94, eyeOffX: 0.38, eyeOffY: -0.30, browLY:  0.35, browRY:  0.35, browLA: -0.45, browRA: -0.45, eyeSmile:  0.30, blush: 1.00, shadow: 0.00, star: 0.00, tears: 0.00 },
          pout:    { tilt: 10.5, pitch:  -2.0, yaw: -12.0, smile: -0.92, mouthOpen: 0.00, mouthZ: -0.42, mouthPress: -0.75, mouthFunnel: 0.55, cheekPuff: 1.00, eyeCeiling: 0.92, eyeOffX: 0.65, eyeOffY:  0.08, browLY: -0.55, browRY: -0.55, browLA: -0.95, browRA: -0.95, eyeSmile: -0.35, blush: 0.68, shadow: 0.00, star: 0.00, tears: 0.00 },
          star:    { tilt: -5.0, pitch:   7.0, yaw:   0.0, smile:  0.95, mouthOpen: 0.44, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.30, cheekPuff: 0.00, eyeCeiling: 1.00, eyeOffX: 0.00, eyeOffY:  0.12, browLY:  0.90, browRY:  0.90, browLA:  0.60, browRA:  0.60, eyeSmile:  0.40, blush: 0.40, shadow: 0.00, star: 1.00, tears: 0.00 },
          curious: { tilt: 16.5, pitch:   4.0, yaw:   5.0, smile: -0.16, mouthOpen: 0.08, mouthZ:  0.42, mouthPress:  0.22, mouthFunnel: 0.72, cheekPuff: 0.00, eyeCeiling: 1.00, eyeOffX: 0.56, eyeOffY:  0.50, browLY:  0.28, browRY:  0.22, browLA:  0.16, browRA:  0.12, eyeSmile:  0.00, blush: 0.00, shadow: 0.00, star: 0.00, tears: 0.00 },
          shadow:  { tilt:  0.0, pitch:  -8.0, yaw:   0.0, smile:  0.44, mouthOpen: 0.00, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.00, cheekPuff: 0.00, eyeCeiling: 0.86, eyeOffX: 0.00, eyeOffY:  0.22, browLY: -0.45, browRY: -0.45, browLA: -0.30, browRA: -0.30, eyeSmile: -0.45, blush: 0.00, shadow: 1.00, star: 0.00, tears: 0.00 },
          tears:   { tilt: -5.5, pitch:  -7.0, yaw:   0.0, smile: -0.55, mouthOpen: 0.14, mouthZ:  0.00, mouthPress: -0.35, mouthFunnel: 0.35, cheekPuff: 0.00, eyeCeiling: 0.90, eyeOffX: 0.00, eyeOffY: -0.22, browLY:  0.55, browRY:  0.55, browLA: -0.95, browRA: -0.95, eyeSmile: -0.20, blush: 0.32, shadow: 0.00, star: 0.00, tears: 1.00 },
          sleepy:  { tilt:  8.0, pitch: -11.5, yaw:   0.0, smile:  0.18, mouthOpen: 0.14, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.25, cheekPuff: 0.00, eyeCeiling: 0.36, eyeOffX: 0.00, eyeOffY: -0.35, browLY: -0.48, browRY: -0.48, browLA: -0.20, browRA: -0.20, eyeSmile:  0.10, blush: 0.18, shadow: 0.00, star: 0.00, tears: 0.00 }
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

          // Restrained ambient micro-mood pulse while quietly accompanying on desktop (never during audition lock, chat, or deep idle).
          if (!isStreaming && !isMoodLocked && activeMood === "gentle" && idleSeconds < 300 && now >= nextAmbientMoodAt) {
            nextAmbientMoodAt = now + 44000 + Math.random() * 34000;
            const pick = Math.random() < 0.60 ? "curious" : "happy";
            const dur = pick === "curious" ? 3200 : 2400;
            window.vesperPet.setMood(pick, dur);
          }

          // Smooth mood posture & facial contour interpolation.
          const preset = moodPresets[activeMood] || moodPresets.gentle;
          const moodLerp = 1 - Math.exp(-dt * 6.5);
          for (const k of Object.keys(moodCur)) {
            let targetVal = preset[k];
            if (k === "eyeCeiling" && activeMood === "gentle") {
              targetVal = (!isStreaming && idleSeconds >= 300)
                ? Math.min(preset.eyeCeiling, 0.68)
                : clamp(preset.eyeCeiling * baseEyeLiveliness, 0.90, 1.00);
            }
            moodCur[k] += (targetVal - moodCur[k]) * moodLerp;
          }

          // Tiered restrained idle life (Tier 1: 0-60s bright calm; Tier 2: 60s-5m soft gaze drift; Tier 3: 5m+ gentle resting).
          idlePhase += dt;
          const isShadow = activeMood === "shadow";
          const isTier2Idle = !isStreaming && !isShadow && activeMood === "gentle" && idleSeconds >= 60;
          const isTier3Idle = !isStreaming && !isShadow && activeMood === "gentle" && idleSeconds >= 300;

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
          const targetEyeX = clamp(gazeTargetX + moodCur.eyeOffX + (isTier2Idle ? saccadeX : 0), -1.0, 1.0);
          const targetEyeY = clamp(gazeTargetY + moodCur.eyeOffY + (isTier2Idle ? saccadeY : 0), -1.0, 1.0);
          eyeCurX += (targetEyeX - eyeCurX) * eyeLerp;
          eyeCurY += (targetEyeY - eyeCurY) * eyeLerp;
          headCurX += (gazeTargetX - headCurX) * headLerp;
          headCurY += (gazeTargetY - headCurY) * headLerp;

          setParamSafe(core, "ParamEyeBallX", clamp(eyeCurX * 0.92, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamEyeBallY", clamp(eyeCurY * 0.80, -1.0, 1.0), 1.0);

          const angleX = clamp(headCurX * (26.0 * headFollowStrength) + moodCur.yaw + idleHeadX, -30.0, 30.0);
          const angleY = clamp(headCurY * (20.0 * headFollowStrength) + moodCur.pitch + idleHeadY + nudgePitch, -30.0, 30.0);
          const angleZ = clamp(
            headCurX * (-8.0 * headFollowStrength)
              + headCurX * headCurY * (-4.0 * headFollowStrength)
              + moodCur.tilt + idleHeadZ + nudgeTilt,
            -30.0,
            30.0
          );
          setParamSafe(core, "ParamAngleX", angleX, 1.0);
          setParamSafe(core, "ParamAngleY", angleY, 1.0);
          setParamSafe(core, "ParamAngleZ", angleZ, 1.0);
          setParamSafe(core, "ParamBodyAngleX", clamp(headCurX * (7.5 * headFollowStrength) + moodCur.yaw * 0.25 + idleHeadX * 0.25, -10.0, 10.0), 1.0);

          // Gentle natural breathing (slower when peacefully drowsy).
          breathPhase += dt * (isTier3Idle || activeMood === "sleepy" ? 1.15 : 1.55);
          const breath = (Math.sin(breathPhase) + 1) * 0.5;
          setParamSafe(core, "ParamBreath", breath, 1.0);

          // Smile baseline & VBridger facial contours (CheekPuff, MouthZ, MouthPressLipOpen, mouthFunnel3).
          const smileBreath = Math.sin(breathPhase * 0.5) * 0.025;
          const liveAudioActive = now < audioLipSyncUntil;
          const vowelFormMod = liveAudioActive ? audioMouthFormDelta : 0;
          setParamSafe(core, "ParamMouthForm", clamp(moodCur.smile + smileBreath + vowelFormMod + (baseMouthForm - 0.28), -1.0, 1.0), 1.0);
          setParamSafe(core, "CheekPuff", clamp(moodCur.cheekPuff, 0.0, 1.0), 1.0);
          setParamSafe(core, "MouthZ", clamp(moodCur.mouthZ, -1.0, 1.0), 1.0);
          setParamSafe(core, "MouthPressLipOpen", clamp(moodCur.mouthPress, -1.0, 1.0), 1.0);
          setParamSafe(core, "mouthFunnel3", clamp(moodCur.mouthFunnel, 0.0, 1.0), 1.0);

          // Eyebrow vertical height (feeds into blink/expression physics).
          setParamSafe(core, "ParamBrowLY", clamp(moodCur.browLY, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamBrowRY", clamp(moodCur.browRY, -1.0, 1.0), 1.0);

          // Automatic natural blink scaled by mood eye ceiling (e.g. happy curved smile or sleepy half-lid).
          if (blinkProgress < 0 && now >= nextBlinkAt) {
            blinkProgress = 0;
          }
          if (blinkProgress >= 0) {
            blinkProgress += dt / (isTier3Idle || activeMood === "sleepy" ? 0.28 : 0.19);
            let eyeOpen = 1.0;
            if (blinkProgress < 0.45) {
              eyeOpen = 1.0 - (blinkProgress / 0.45);
            } else if (blinkProgress < 1.0) {
              eyeOpen = (blinkProgress - 0.45) / 0.55;
            } else {
              blinkProgress = -1;
              nextBlinkAt = now + (isTier3Idle || activeMood === "sleepy" ? 4200 : 2600) + Math.random() * 3400;
              eyeOpen = 1.0;
            }
            const smoothEye = eyeOpen * eyeOpen * (3 - 2 * eyeOpen) * moodCur.eyeCeiling;
            setParamSafe(core, "ParamEyeLOpen", smoothEye, 1.0);
            setParamSafe(core, "ParamEyeROpen", smoothEye, 1.0);
          } else {
            setParamSafe(core, "ParamEyeLOpen", moodCur.eyeCeiling, 1.0);
            setParamSafe(core, "ParamEyeROpen", moodCur.eyeCeiling, 1.0);
          }

          // Real-time audio RMS lip-sync takes priority when TTS is speaking; otherwise fall back to streaming rhythm.
          if (liveAudioActive) {
            setParamSafe(core, "ParamMouthOpenY", clamp(audioMouthOpenY, 0.0, 0.96), 1.0);
          } else if (isStreaming) {
            speechPhase += dt * 18.5;
            speechEnergy = Math.max(0.42, speechEnergy * Math.exp(-dt * 3.2));
            const wave = 0.18 + Math.abs(Math.sin(speechPhase)) * 0.52 + Math.abs(Math.sin(speechPhase * 1.67 + 0.8)) * 0.30;
            const mouthOpen = Math.min(0.92, wave * speechEnergy);
            setParamSafe(core, "ParamMouthOpenY", mouthOpen, 1.0);
          } else if (speechEnergy > 0.01) {
            speechEnergy *= Math.exp(-dt * 14.0);
            setParamSafe(core, "ParamMouthOpenY", Math.min(0.4, speechEnergy * 0.35), 1.0);
          } else {
            setParamSafe(core, "ParamMouthOpenY", moodCur.mouthOpen, 1.0);
          }
        }

        // Runs AFTER physics.evaluate() so PhysicsSetting15 (Weight=100) cannot wipe out
        // EYESmile, brow angles, blush, star eyes, tears, or twilight shadow veil.
        function onBeforeModelUpdate() {
          if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.coreModel) return;
          const core = currentModel.internalModel.coreModel;
          setParamSafe(core, "EYESmile", clamp(moodCur.eyeSmile, -1.0, 1.0), 1.0);
          setParamSafe(core, "EYESmile2", clamp(moodCur.eyeSmile, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamBrowLAngle", clamp(moodCur.browLA, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamBrowRAngle", clamp(moodCur.browRA, -1.0, 1.0), 1.0);
          setParamSafe(core, "Param10", clamp(moodCur.blush, 0.0, 1.0), 1.0);
          setParamSafe(core, "Param11", clamp(moodCur.shadow, 0.0, 1.0), 1.0);
          setParamSafe(core, "Param13", clamp(moodCur.star, 0.0, 1.0), 1.0);
          setParamSafe(core, "Param8", clamp(moodCur.tears, 0.0, 1.0), 1.0);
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
            model.internalModel.on("beforeModelUpdate", onBeforeModelUpdate);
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
            isMoodLocked = (key !== "gentle" && durationMs === 0);
            if (key !== "gentle" && durationMs > 0) {
              moodResetTimer = setTimeout(() => {
                activeMood = "gentle";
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
          setAudioLipSync(openY, formDelta = 0) {
            const o = Math.max(0, Math.min(0.96, Number(openY) || 0));
            const f = Math.max(-0.35, Math.min(0.35, Number(formDelta) || 0));
            audioMouthOpenY = o;
            audioMouthFormDelta = f;
            audioLipSyncUntil = o > 0.004 ? performance.now() + 260 : 0;
            if (o > 0.02) {
              idleSeconds = 0;
            }
          },
          setExpression(name, durationMs = 0) {
            const alias = name === "star_eye" ? "star" : name;
            window.vesperPet.setMood(alias, durationMs || 4800);
          },
          clearExpression() {
            window.vesperPet.setMood("gentle", 0);
          },
          setMouthForm(val) {
            baseMouthForm = Math.max(-1, Math.min(1, Number(val) || 0));
          },
          setAffective(mouthForm, eyeLiveliness) {
            baseMouthForm = Math.max(-1, Math.min(1, Number(mouthForm) || 0.28));
            baseEyeLiveliness = Math.max(0.90, Math.min(1.0, Number(eyeLiveliness) || 1.0));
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
