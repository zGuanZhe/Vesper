import Foundation
import WebKit

/// Serves local Live2D runtime scripts, stage HTML, and unpacked Live2D model assets
/// offline to the companion WKWebView via `vesper-companion://` without opening any TCP port.
final class CompanionSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "vesper-companion"

    private let runtimeDirectory: URL
    private let accessoriesDirectory: URL
    private let outfitsDirectory: URL
    private let modelDirectoryProvider: @Sendable () -> URL

    init(
        runtimeDirectory: URL,
        accessoriesDirectory: URL,
        outfitsDirectory: URL,
        modelDirectoryProvider: @escaping @Sendable () -> URL
    ) {
        self.runtimeDirectory = runtimeDirectory
        self.accessoriesDirectory = accessoriesDirectory
        self.outfitsDirectory = outfitsDirectory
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
        case "accessories":
            baseDir = accessoriesDirectory
        case "outfits":
            baseDir = outfitsDirectory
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
        let speechQueue = [];
        let curViseme = null;
        let curVisemeElapsed = 0;
        let curVisemeDuration = 0.28;
        let smoothMouthOpen = 0;
        let smoothJawOpen = 0;
        let smoothSpeechForm = 0;
        let smoothSpeechFunnel = 0;
        let smoothSpeechPucker = 0;
        let audioMouthOpenY = 0;
        let audioMouthFormDelta = 0;
        let audioLipSyncUntil = 0;

        // Calibrated VBridger A/I/U/E/O viseme targets verified against hiyori.moc3 vertex displacements
        // (ParamMouthOpenY + JawOpen + ParamMouthForm + mouthFunnel3 + mouthPucker).
        const visemeProfiles = {
          a: { open: 0.48, jaw: 0.28, form:  0.14, funnel: 0.06, pucker: -0.06, dur: 0.29 },
          e: { open: 0.34, jaw: 0.16, form:  0.24, funnel: 0.00, pucker: -0.14, dur: 0.28 },
          i: { open: 0.21, jaw: 0.08, form:  0.34, funnel: 0.00, pucker: -0.22, dur: 0.26 },
          o: { open: 0.38, jaw: 0.20, form: -0.32, funnel: 0.46, pucker:  0.24, dur: 0.30 },
          u: { open: 0.21, jaw: 0.08, form: -0.38, funnel: 0.34, pucker:  0.48, dur: 0.28 },
          p: { open: 0.00, jaw: 0.00, form:  0.00, funnel: 0.00, pucker:  0.00, dur: 0.19 },
          P: { open: 0.00, jaw: 0.00, form:  0.00, funnel: 0.00, pucker:  0.00, dur: 0.34 }
        };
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

        // Removable companion head accessory (e.g. Santa hat) anchored to live head-crown drawables.
        let activeAccessory = "none";
        let activeOutfit = "lavenderPajama";
        let outfitApplyGen = 0;
        let originalModelTextures = [];
        let swappedOutfitTextures = [];
        let hatSprite = null;
        let hatTexture = null;
        let crownDrawableIndices = [];
        let baseHeadWidth = 0;
        let baseHeadHeight = 0;
        let hatSmoothX = null;
        let hatSmoothY = null;
        let hatSpringAngle = 0;
        let hatSpringAngleVel = 0;
        let hatSpringY = 0;
        let hatSpringYVel = 0;
        let lastAppliedAngleX = 0;
        let lastAppliedAngleY = 0;
        let lastAppliedAngleZ = 0;
        let prevAppliedAngleZ = 0;

        // 60fps phase-locked tempo-adaptive musical performance (adapts sway cadence, nod sharpness,
        // full-body bounce, eyes-closed savoring, humming, and note pacing across slow/mid/upbeat tracks).
        let musicTargetEnergy = 0;
        let musicEnergySmooth = 0;
        let musicTargetBPM = 88;
        let musicBpmSmooth = 88;
        let musicTargetTempoNorm = 0.35;
        let musicTempoNormSmooth = 0.35;
        let musicTargetPunch = 0.40;
        let musicPunchSmooth = 0.40;
        let musicBeatImpulse = 0;
        let musicHalfTimeMode = false;
        let musicActive = false;
        let musicActiveMix = 0;
        let musicStrength = 1.0;
        let musicLastBeatSerial = 0;
        let musicPhase = 0;
        let musicPhaseCorrection = 0;
        let mYaw = 0;
        let mPitch = 0;
        let mTilt = 0;
        let mPosX = 0;
        let mPosY = 0;
        let mShoulderY = 0;
        let mArm = 0;
        let mBrow = 0;
        let mEyeX = 0;
        let mEyeY = 0;
        let mSavorMix = 0;
        let mHumMix = 0;
        let musicGrooveLevel = 0;

        // Luminous floating music notes (♪ ♫ ♩) spawned gently beside Hiyori while grooving.
        const musicNotesLayer = new PIXI.Container();
        app.stage.addChild(musicNotesLayer);
        const activeMusicNotes = [];
        let nextMusicNoteAt = 0;
        let lastCrownStageX = 120;
        let lastCrownStageY = 95;
        let lastHeadOpeningPx = 95;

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
          happy:   { tilt: -3.5, pitch:   3.8, yaw:   0.0, smile:  1.00, mouthOpen: 0.36, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.00, cheekPuff: 0.15, eyeCeiling: 0.00, eyeOffX: 0.00, eyeOffY:  0.05, browLY:  0.72, browRY:  0.72, browLA:  0.45, browRA:  0.45, eyeSmile:  1.00, blush: 0.48, shadow: 0.00, star: 0.00, tears: 0.00 },
          blush:   { tilt:  4.2, pitch:  -4.0, yaw:   4.2, smile:  0.50, mouthOpen: 0.04, mouthZ: -0.22, mouthPress:  0.35, mouthFunnel: 0.20, cheekPuff: 0.18, eyeCeiling: 0.94, eyeOffX: 0.38, eyeOffY: -0.30, browLY:  0.35, browRY:  0.35, browLA: -0.45, browRA: -0.45, eyeSmile:  0.30, blush: 1.00, shadow: 0.00, star: 0.00, tears: 0.00 },
          pout:    { tilt:  5.0, pitch:  -1.8, yaw:  -9.0, smile: -0.92, mouthOpen: 0.00, mouthZ: -0.42, mouthPress: -0.75, mouthFunnel: 0.55, cheekPuff: 1.00, eyeCeiling: 0.92, eyeOffX: 0.65, eyeOffY:  0.08, browLY: -0.55, browRY: -0.55, browLA: -0.95, browRA: -0.95, eyeSmile: -0.35, blush: 0.68, shadow: 0.00, star: 0.00, tears: 0.00 },
          star:    { tilt: -2.5, pitch:   5.0, yaw:   0.0, smile:  0.95, mouthOpen: 0.44, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.30, cheekPuff: 0.00, eyeCeiling: 1.00, eyeOffX: 0.00, eyeOffY:  0.12, browLY:  0.90, browRY:  0.90, browLA:  0.60, browRA:  0.60, eyeSmile:  0.40, blush: 0.40, shadow: 0.00, star: 1.00, tears: 0.00 },
          curious: { tilt:  6.5, pitch:   2.5, yaw:   3.0, smile: -0.16, mouthOpen: 0.08, mouthZ:  0.42, mouthPress:  0.22, mouthFunnel: 0.72, cheekPuff: 0.00, eyeCeiling: 1.00, eyeOffX: 0.56, eyeOffY:  0.50, browLY:  0.28, browRY:  0.22, browLA:  0.16, browRA:  0.12, eyeSmile:  0.00, blush: 0.00, shadow: 0.00, star: 0.00, tears: 0.00 },
          shadow:  { tilt:  0.0, pitch:  -4.0, yaw:   0.0, smile:  0.44, mouthOpen: 0.00, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.00, cheekPuff: 0.00, eyeCeiling: 0.90, eyeOffX: 0.00, eyeOffY:  0.18, browLY: -0.24, browRY: -0.24, browLA: -0.20, browRA: -0.20, eyeSmile: -0.18, blush: 0.00, shadow: 0.38, star: 0.00, tears: 0.00 },
          tears:   { tilt: -2.8, pitch:  -5.0, yaw:   0.0, smile: -0.55, mouthOpen: 0.14, mouthZ:  0.00, mouthPress: -0.35, mouthFunnel: 0.35, cheekPuff: 0.00, eyeCeiling: 0.90, eyeOffX: 0.00, eyeOffY: -0.22, browLY:  0.55, browRY:  0.55, browLA: -0.95, browRA: -0.95, eyeSmile: -0.20, blush: 0.32, shadow: 0.00, star: 0.00, tears: 1.00 },
          sleepy:  { tilt:  4.0, pitch:  -8.5, yaw:   0.0, smile:  0.18, mouthOpen: 0.14, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.25, cheekPuff: 0.00, eyeCeiling: 0.36, eyeOffX: 0.00, eyeOffY: -0.35, browLY: -0.48, browRY: -0.48, browLA: -0.20, browRA: -0.20, eyeSmile:  0.10, blush: 0.18, shadow: 0.00, star: 0.00, tears: 0.00 }
        };

        function layoutModel() {
          if (!currentModel) return;
          const w = window.innerWidth;
          const h = window.innerHeight;
          const bounds = currentModel.internalModel?.originalWidth
            ? { w: currentModel.internalModel.originalWidth, h: currentModel.internalModel.originalHeight }
            : { w: currentModel.width || 1000, h: currentModel.height || 1500 };

          // Bust-up close-up framing tucked cleanly into the bottom-left corner of the screen.
          // Preserve a subtle headroom margin when wearing a head accessory so the peak never clips.
          const effectiveOffset = activeAccessory !== "none"
            ? Math.max(verticalOffsetRatio, 0.17)
            : verticalOffsetRatio;
          const targetHeight = h * 2.55;
          const scale = Math.min((w * 3.15) / bounds.w, targetHeight / bounds.h);
          currentModel.anchor.set(0.5, 0.0);
          currentModel.scale.set(scale);
          currentModel.x = w * 0.48;
          currentModel.y = h * effectiveOffset;
          hatSmoothX = null;
          hatSmoothY = null;
        }

        function calibrateCrownDrawables() {
          crownDrawableIndices = [];
          baseHeadWidth = 0;
          baseHeadHeight = 0;
          if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.coreModel) return;

          const internal = currentModel.internalModel;
          const core = internal.coreModel;
          const count = core.getDrawableCount ? core.getDrawableCount() : 0;
          if (!count) return;

          let charMinY = Infinity;
          let charMaxY = -Infinity;
          const visibleBoxes = [];

          for (let i = 0; i < count; i++) {
            const op = core.getDrawableOpacity ? core.getDrawableOpacity(i) : 0;
            const vc = core.getDrawableVertexCount ? core.getDrawableVertexCount(i) : 0;
            if (op < 0.45 || vc < 4) continue;
            const b = internal.getDrawableBounds(i);
            if (!b || !isFinite(b.x) || !isFinite(b.y) || b.width < 12 || b.height < 12) continue;
            if (b.y < charMinY) charMinY = b.y;
            if (b.y + b.height > charMaxY) charMaxY = b.y + b.height;
            visibleBoxes.push({ i, b });
          }

          if (!visibleBoxes.length || !isFinite(charMinY)) return;
          const charHeight = Math.max(100, charMaxY - charMinY);
          const crownCutY = charMinY + charHeight * 0.09;
          const templeCutY = charMinY + charHeight * 0.16;

          // Collect top-crown drawables (hair crown / bangs) for live frame-by-frame tracking.
          for (const item of visibleBoxes) {
            if (item.b.y <= crownCutY && item.b.width <= charHeight * 0.55) {
              crownDrawableIndices.push(item.i);
            }
          }
          if (!crownDrawableIndices.length) {
            visibleBoxes.sort((a, b) => a.b.y - b.b.y);
            crownDrawableIndices = visibleBoxes.slice(0, 6).map(x => x.i);
          }

          // Measure temple-level head width across the upper head slice so hat scale matches any model.
          let headMinX = Infinity;
          let headMaxX = -Infinity;
          for (const item of visibleBoxes) {
            if (item.b.y > templeCutY || item.b.width > charHeight * 0.42) continue;
            const verts = internal.getDrawableVertices(item.i);
            for (let k = 0; k < verts.length; k += 2) {
              const vx = verts[k];
              const vy = verts[k + 1];
              if (vy >= charMinY + charHeight * 0.015 && vy <= charMinY + charHeight * 0.125) {
                if (vx < headMinX) headMinX = vx;
                if (vx > headMaxX) headMaxX = vx;
              }
            }
          }

          if (isFinite(headMinX) && headMaxX > headMinX + 40) {
            baseHeadWidth = headMaxX - headMinX;
          } else {
            baseHeadWidth = charHeight * 0.24;
          }
          baseHeadHeight = charHeight * 0.18;
        }

        function ensureHatSprite() {
          if (hatSprite) return hatSprite;
          hatTexture = PIXI.Texture.from("vesper-companion://accessories/santa_hat.png");
          hatSprite = new PIXI.Sprite(hatTexture);
          // True geometric center of the white fur cuff opening (x = 0.385, excluding right pom-pom)
          // so left & right cuff edges wrap symmetrically onto both temples with zero air gap.
          hatSprite.anchor.set(0.385, 0.74);
          hatSprite.visible = false;
          app.stage.addChild(hatSprite);
          return hatSprite;
        }

        function spawnMusicNote() {
          const glyphs = ["♪", "♫", "♩"];
          const glyph = glyphs[Math.floor(Math.random() * glyphs.length)];
          const palette = [0xEADFFF, 0xD4BEFF, 0xF7ECFF];
          const color = palette[Math.floor(Math.random() * palette.length)];
          const txt = new PIXI.Text(glyph, {
            fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Rounded', sans-serif",
            fontSize: 13 + Math.floor(Math.random() * 4),
            fontWeight: "600",
            fill: color,
            dropShadow: true,
            dropShadowColor: 0x8F6DFF,
            dropShadowBlur: 6,
            dropShadowAlpha: 0.72,
            dropShadowDistance: 0
          });
          txt.anchor.set(0.5);
          const side = Math.random() < 0.62 ? 1 : -1;
          const startX = lastCrownStageX + side * (lastHeadOpeningPx * (0.56 + Math.random() * 0.24));
          const startY = lastCrownStageY + 12 + Math.random() * 34;
          txt.x = startX;
          txt.y = startY;
          txt.alpha = 0;
          musicNotesLayer.addChild(txt);
          const noteTempo = musicTempoNormSmooth;
          activeMusicNotes.push({
            sprite: txt,
            startX,
            startY,
            age: 0,
            life: (2.75 - noteTempo * 0.95) + Math.random() * 0.55,
            driftX: side * (6.5 + noteTempo * 4.5 + Math.random() * 6),
            swayAmp: 3.8 + (1.0 - noteTempo) * 2.4 + Math.random() * 2.5,
            swayPhase: Math.random() * Math.PI * 2,
            rise: 34 + noteTempo * 12 + Math.random() * 14,
            tiltDir: side
          });
        }

        function updateMusicNotes(dt) {
          const now = performance.now();
          const maxNotes = musicTempoNormSmooth > 0.65 ? 5 : 4;
          if (musicActiveMix > 0.35 && musicGrooveLevel > 0.18 && now >= nextMusicNoteAt && activeMusicNotes.length < maxNotes) {
            spawnMusicNote();
            const intervalMs = clamp(2150 - musicTempoNormSmooth * 1050 - musicEnergySmooth * 260, 720, 2250);
            nextMusicNoteAt = now + intervalMs + Math.random() * (220 + (1.0 - musicTempoNormSmooth) * 260);
          }

          for (let i = activeMusicNotes.length - 1; i >= 0; i--) {
            const n = activeMusicNotes[i];
            n.age += dt;
            const p = n.age / n.life;
            if (p >= 1.0) {
              musicNotesLayer.removeChild(n.sprite);
              n.sprite.destroy();
              activeMusicNotes.splice(i, 1);
              continue;
            }
            const easeOut = 1 - Math.pow(1 - p, 2);
            n.sprite.x = n.startX + n.driftX * easeOut + Math.sin(n.age * 3.4 + n.swayPhase) * n.swayAmp;
            n.sprite.y = n.startY - n.rise * p;
            n.sprite.rotation = Math.sin(n.age * 3.0 + n.swayPhase) * 0.16 + n.tiltDir * 0.08;
            const fadeIn = Math.min(1.0, p / 0.18);
            const fadeOut = Math.min(1.0, (1.0 - p) / 0.34);
            const vis = Math.min(fadeIn, fadeOut) * Math.max(0.25, musicActiveMix);
            n.sprite.alpha = clamp(vis * 0.88, 0, 0.9);
            const s = 0.78 + Math.sin(p * Math.PI) * 0.24;
            n.sprite.scale.set(s);
          }
        }

        function updateAccessoryOverlay(dt) {
          updateMusicNotes(dt);

          if (!currentModel || !currentModel.internalModel) {
            if (hatSprite) hatSprite.visible = false;
            return;
          }
          if (!crownDrawableIndices.length) {
            calibrateCrownDrawables();
          }

          const internal = currentModel.internalModel;
          if (crownDrawableIndices.length) {
            let minY = Infinity;
            for (let c = 0; c < crownDrawableIndices.length; c++) {
              const verts = internal.getDrawableVertices(crownDrawableIndices[c]);
              for (let k = 0; k < verts.length; k += 2) {
                const vy = verts[k + 1];
                if (vy < minY) minY = vy;
              }
            }
            if (isFinite(minY)) {
              const crownBand = Math.max(24, baseHeadHeight * 0.24);
              let bandMinX = Infinity;
              let bandMaxX = -Infinity;
              for (let c = 0; c < crownDrawableIndices.length; c++) {
                const verts = internal.getDrawableVertices(crownDrawableIndices[c]);
                for (let k = 0; k < verts.length; k += 2) {
                  const vx = verts[k];
                  const vy = verts[k + 1];
                  if (vy <= minY + crownBand) {
                    if (vx < bandMinX) bandMinX = vx;
                    if (vx > bandMaxX) bandMaxX = vx;
                  }
                }
              }
              const localCrownX = isFinite(bandMinX) ? (bandMinX + bandMaxX) * 0.5 : (internal.originalWidth * 0.5);
              const globalCrown = currentModel.toGlobal(new PIXI.Point(localCrownX, minY));
              lastCrownStageX = globalCrown.x;
              lastCrownStageY = globalCrown.y;
            }
          }

          if (activeAccessory !== "santaHat") {
            if (hatSprite) hatSprite.visible = false;
            return;
          }
          const sprite = ensureHatSprite();
          if (!hatTexture || !hatTexture.valid || hatTexture.width < 10 || !crownDrawableIndices.length) {
            sprite.visible = false;
            return;
          }

          // Heavily damped micro-give so the hat remains firmly worn on her skull.
          const dAngleZ = (lastAppliedAngleZ - prevAppliedAngleZ) / Math.max(dt, 0.008);
          prevAppliedAngleZ = lastAppliedAngleZ;
          hatSpringAngleVel += (-dAngleZ * 0.018 - hatSpringAngle * 62.0 - hatSpringAngleVel * 12.5) * dt;
          hatSpringAngle = clamp(hatSpringAngle + hatSpringAngleVel * dt, -1.8, 1.8);

          const musicBounce = musicGrooveLevel > 0.01 ? Math.sin(musicPhase - 0.50) * 0.9 * musicGrooveLevel : 0;
          hatSpringY += (musicBounce - hatSpringY) * (1 - Math.exp(-dt * 14.0));

          // Calibrated to hug Hiyori's forehead/temples tightly with zero side air-gap (inner cuff spans ~0.72 of PNG width).
          const targetOpeningPx = baseHeadWidth * currentModel.scale.x * 0.585;
          lastHeadOpeningPx = targetOpeningPx;
          const baseScale = clamp((targetOpeningPx / 0.72) / hatTexture.width, 0.08, 1.5);
          const yawCompress = 1.0 - Math.abs(lastAppliedAngleX) * 0.0020;
          const pitchStretch = 1.0 - lastAppliedAngleY * 0.0030;

          // Seated deeply down onto her upper forehead/crown so both temples tuck flush inside the white fur cuff.
          const targetX = lastCrownStageX + lastAppliedAngleX * 0.24 * currentModel.scale.x;
          const targetY = lastCrownStageY + targetOpeningPx * 0.68 - lastAppliedAngleY * 0.14 * currentModel.scale.x + hatSpringY;

          if (hatSmoothX === null || hatSmoothY === null) {
            hatSmoothX = targetX;
            hatSmoothY = targetY;
          } else {
            const follow = 1 - Math.exp(-dt * 36.0);
            hatSmoothX += (targetX - hatSmoothX) * follow;
            hatSmoothY += (targetY - hatSmoothY) * follow;
          }

          sprite.x = hatSmoothX;
          sprite.y = hatSmoothY;
          sprite.scale.set(baseScale * yawCompress, baseScale * pitchStretch);
          sprite.rotation = ((2.2 + lastAppliedAngleZ * 0.97 + hatSpringAngle) * Math.PI) / 180;
          sprite.visible = true;
        }

        app.ticker.add((delta) => {
          const dt = Math.min(Math.max((delta / 60), 0.004), 0.05);
          updateAccessoryOverlay(dt);
        }, null, PIXI.UPDATE_PRIORITY.LOW);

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

        // Safely drives any model parameter using a normalized signed offset in [-1, 1] relative
        // to the model's exact [min, default, max] bounds so body/shoulder/arm rigs never over-deform.
        function setParamNorm(core, id, signedNorm) {
          try {
            const idx = core.getParameterIndex(id);
            if (idx < 0) return;
            const lo = core.getParameterMinimumValue(idx);
            const hi = core.getParameterMaximumValue(idx);
            const def = core.getParameterDefaultValue(idx);
            const n = clamp(signedNorm, -1.0, 1.0);
            const val = n >= 0 ? def + (hi - def) * n : def + (def - lo) * n;
            core.setParameterValueByIndex(idx, clamp(val, lo, hi));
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

          // Smooth mood posture & facial contour interpolation (head pose transitions gentler to avoid swing).
          const preset = moodPresets[activeMood] || moodPresets.gentle;
          const moodLerp = 1 - Math.exp(-dt * 6.5);
          const headMoodLerp = 1 - Math.exp(-dt * 4.0);
          for (const k of Object.keys(moodCur)) {
            let targetVal = preset[k];
            if (k === "eyeCeiling" && activeMood === "gentle") {
              targetVal = (!isStreaming && idleSeconds >= 300)
                ? Math.min(preset.eyeCeiling, 0.68)
                : clamp(preset.eyeCeiling * baseEyeLiveliness, 0.90, 1.00);
            }
            const rate = (k === "tilt" || k === "pitch" || k === "yaw") ? headMoodLerp : moodLerp;
            moodCur[k] += (targetVal - moodCur[k]) * rate;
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
            idleHeadX = Math.sin(idlePhase * 0.36) * 2.4;
            idleHeadY = Math.sin(idlePhase * 0.26 + 0.6) * 1.3 - (isTier3Idle ? 2.8 : 0.0);
            idleHeadZ = Math.sin(idlePhase * 0.29 + 1.1) * 0.75;
            if (isTier3Idle) {
              const dozeCycle = (idlePhase % 14.0);
              if (dozeCycle < 2.2) {
                idleHeadY -= Math.sin((dozeCycle / 2.2) * Math.PI) * 3.0;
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
              nudgePitch = -3.2 * env;
            } else if (nudgeType === "finish") {
              nudgePitch = -2.4 * env;
              nudgeTilt = 0.9 * env;
            } else if (nudgeType === "wake") {
              nudgePitch = 3.6 * env;
              nudgeTilt = -1.0 * env;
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

          // Tempo-adaptive 60fps full-body musical listening performance:
          // Smoothly shifts choreography between dreamy slow ballads (~54-84 BPM),
          // relaxed mid-tempo pop/R&B (~84-120 BPM), and crisp upbeat rock/anime/EDM (~120-176 BPM).
          const liveAudioActive = now < audioLipSyncUntil;
          const allowMusicGroove = musicActive
            && !isStreaming
            && !liveAudioActive
            && activeMood !== "sleepy"
            && activeMood !== "tears"
            && activeMood !== "shadow";
          const mixTarget = allowMusicGroove ? 1.0 : 0.0;
          musicActiveMix += (mixTarget - musicActiveMix) * (1 - Math.exp(-dt * (allowMusicGroove ? 2.6 : 3.4)));
          musicEnergySmooth += ((allowMusicGroove ? musicTargetEnergy : 0.0) - musicEnergySmooth) * (1 - Math.exp(-dt * 3.4));
          const bpmFollowRate = Math.abs(musicTargetBPM - musicBpmSmooth) > 10 ? 4.4 : 2.6;
          musicBpmSmooth += (musicTargetBPM - musicBpmSmooth) * (1 - Math.exp(-dt * bpmFollowRate));
          musicTempoNormSmooth += (musicTargetTempoNorm - musicTempoNormSmooth) * (1 - Math.exp(-dt * 2.8));
          musicPunchSmooth += (musicTargetPunch - musicPunchSmooth) * (1 - Math.exp(-dt * 3.0));

          // Hysteresis prevents glitchy oscillations around hyper-fast (>160 BPM) tracks:
          // 54..158 BPM drives 1:1 true tempo (>2.5x speed contrast), while >160 BPM uses a heavy half-time
          // head groove + crisp double-time shoulder/eyebrow spark so her neck never vibrates unnaturally.
          if (!musicHalfTimeMode && musicBpmSmooth > 160) {
            musicHalfTimeMode = true;
          } else if (musicHalfTimeMode && musicBpmSmooth < 142) {
            musicHalfTimeMode = false;
          }
          const effectiveBeatBPM = musicHalfTimeMode ? (musicBpmSmooth * 0.5) : musicBpmSmooth;
          const doubleTimeSpark = musicHalfTimeMode ? clamp((musicBpmSmooth - 144) / 26.0, 0.0, 1.0) : 0.0;

          // Smooth attack-decay organic accent on real drum hits (subtle on ballads, punchy on fast drums).
          musicBeatImpulse *= Math.exp(-dt * (7.2 + musicTempoNormSmooth * 6.5));
          if (musicBeatImpulse < 0.004) musicBeatImpulse = 0;

          if (musicActiveMix > 0.005) {
            const omega = (Math.PI * 2) * (effectiveBeatBPM / 60.0);
            const corrStep = musicPhaseCorrection * (1 - Math.exp(-dt * 5.2));
            musicPhaseCorrection -= corrStep;
            musicPhase += dt * omega + corrStep;
            if (musicPhase > Math.PI * 256) {
              musicPhase -= Math.PI * 256;
            }
          }

          const tn = musicTempoNormSmooth;
          const slowW = clamp(1.0 - tn * 2.0, 0.0, 1.0);
          const fastW = clamp((tn - 0.5) * 2.0, 0.0, 1.0);
          const midW = Math.max(0.0, 1.0 - slowW - fastW);

          const groove = musicActiveMix * musicStrength * (0.48 + 0.52 * musicEnergySmooth);
          musicGrooveLevel = groove;

          // 16-beat (4-bar) musical phrasing adapted by rhythm style:
          // - Slow ballad: longer warm eyes-closed swaying (beats 6..13), gentle dreamy breathing
          // - Mid pop: balanced 4-bar groove -> Bar 3 savoring -> Bar 4 soft humming
          // - Upbeat fast: bright awake energetic groove with brief smiling eye-squint & lively humming
          const cycleBeat = ((musicPhase / (Math.PI * 2)) % 16 + 16) % 16;
          const savorStart = 6.0 * slowW + 8.0 * midW + 9.6 * fastW;
          const savorEnd = 13.0 * slowW + 12.0 * midW + 12.2 * fastW;
          const savorGain = 1.0 * slowW + 0.92 * midW + 0.45 * fastW;
          let targetSavor = 0;
          if (cycleBeat >= savorStart && cycleBeat <= savorEnd && musicEnergySmooth >= 0.22 && activeMood === "gentle") {
            const span = Math.max(1.5, savorEnd - savorStart);
            targetSavor = Math.sin(((cycleBeat - savorStart) / span) * Math.PI) * musicActiveMix * savorGain;
          }
          let targetHum = 0;
          if (cycleBeat >= 12.0 && cycleBeat <= 15.8 && activeMood === "gentle") {
            targetHum = Math.sin(((cycleBeat - 12.0) / 3.8) * Math.PI) * musicActiveMix * (0.65 * slowW + 1.0 * midW + 0.95 * fastW);
          }
          mSavorMix += (targetSavor - mSavorMix) * (1 - Math.exp(-dt * 4.0));
          mHumMix += (targetHum - mHumMix) * (1 - Math.exp(-dt * 5.0));

          // 1. Beat-aligned full-body groove & natural 4-beat bar sway:
          // `musicPhase = 0 (mod 2π)` is locked to confirmed beats, so `(1 + cos(phase - lag)) * 0.5`
          // peaks RIGHT ON THE BEAT (not 180° inverted on the off-beat), and `cos(phase * 0.25)`
          // lands left/right sway cleanly on Beats 1 & 3 (3.7s slow ballad -> 2.5s mid pop -> 1.7s upbeat)
          // without frantic left-right whipping.
          const beatExp = 1.10 * slowW + 1.65 * midW + 2.35 * fastW;
          const beatDip = Math.pow((1.0 + Math.cos(musicPhase - 0.18)) * 0.5, beatExp);
          const barSway = Math.cos(musicPhase * 0.25 - 0.22);
          const phraseDrift = Math.sin(musicPhase * 0.125);
          const impulseAccent = musicBeatImpulse * (0.20 * slowW + 0.65 * midW + 1.05 * fastW);

          const posYBase = 0.05 * slowW + 0.12 * midW + 0.16 * fastW;
          const posYDip = 0.11 * slowW + 0.34 * midW + 0.48 * fastW;
          const targetPosY = (posYBase - beatDip * posYDip - impulseAccent * 0.09) * groove;

          const posXAmp = 0.28 * slowW + 0.23 * midW + 0.18 * fastW;
          const targetPosX = (barSway * posXAmp + phraseDrift * (0.10 * slowW + 0.06 * midW)) * groove;

          const shoulderDip = 0.09 * slowW + 0.24 * midW + 0.35 * fastW;
          const doubleTimeLift = doubleTimeSpark * Math.sin(musicPhase * 2.0) * 0.06;
          const targetShoulderY = (0.06 - beatDip * shoulderDip - impulseAccent * 0.07 + barSway * 0.12 + doubleTimeLift) * groove;
          const targetArm = (0.08 * slowW + 0.14 * midW + 0.19 * fastW + Math.abs(barSway) * (0.10 + 0.06 * fastW)) * groove;

          // 2. Tempo-differentiated head choreography:
          // - Slow ballad (60-80 BPM): unhurried 3.5-4s wide pendulum tilt + barely-there soft breath nod
          // - Mid pop (85-115 BPM): relaxed 2.2-2.8s bar sway + warm on-beat nod
          // - Upbeat (120-160 BPM): crisp on-beat nod & body bounce + brisk 1.6-1.9s bar sway (no frantic double-shake)
          const savorTiltBoost = 1.0 + 0.20 * mSavorMix;
          const tiltAmp = (6.6 * slowW + 4.9 * midW + 4.1 * fastW) * savorTiltBoost;
          const targetMusicTilt = (barSway * tiltAmp + phraseDrift * (1.4 * slowW + 0.8 * midW)) * groove;

          const nodDip = Math.pow((1.0 + Math.cos(musicPhase - 0.24)) * 0.5, beatExp);
          const nodAmp = 1.25 * slowW + 3.95 * midW + 5.45 * fastW;
          const pitchLift = 1.6 * slowW + 1.0 * midW + 0.8 * fastW;
          const targetMusicPitch = (pitchLift - nodDip * nodAmp - impulseAccent * 1.45 + mSavorMix * 3.2) * groove;

          const yawAmp = 6.2 * slowW + 5.0 * midW + 4.0 * fastW;
          const targetMusicYaw = (Math.cos(musicPhase * 0.25 - 0.50) * yawAmp + phraseDrift * (1.8 * slowW + 1.0 * midW)) * groove;

          // 3. Playful eyebrow accent on beats + dreamy gaze drift
          const upbeatAccent = Math.pow((1.0 - Math.cos(musicPhase - 0.20)) * 0.5, 1.8 + 0.8 * fastW);
          const targetBrow = (0.08 + upbeatAccent * (0.10 * slowW + 0.20 * midW + 0.28 * fastW) + impulseAccent * 0.09 + mSavorMix * 0.15) * groove;
          const targetMusicEyeX = Math.cos(musicPhase * 0.25 - 0.35) * (0.32 * slowW + 0.26 * midW + 0.20 * fastW) * groove * (1.0 - mSavorMix * 0.6);
          const targetMusicEyeY = (Math.sin(musicPhase * 0.25) * 0.12 + 0.12 * mSavorMix) * groove;

          // Tempo-adaptive output smoothing: velvety slow ballads (6.8/s) vs crisp responsive fast beats (18.5/s).
          const musicOutLerp = 1 - Math.exp(-dt * (6.8 + tn * 11.7));
          mTilt += (targetMusicTilt - mTilt) * musicOutLerp;
          mPitch += (targetMusicPitch - mPitch) * musicOutLerp;
          mYaw += (targetMusicYaw - mYaw) * musicOutLerp;
          mPosX += (targetPosX - mPosX) * musicOutLerp;
          mPosY += (targetPosY - mPosY) * musicOutLerp;
          mShoulderY += (targetShoulderY - mShoulderY) * musicOutLerp;
          mArm += (targetArm - mArm) * musicOutLerp;
          mBrow += (targetBrow - mBrow) * musicOutLerp;
          mEyeX += (targetMusicEyeX - mEyeX) * musicOutLerp;
          mEyeY += (targetMusicEyeY - mEyeY) * musicOutLerp;

          const effFollow = headFollowStrength * (1.0 - 0.55 * musicActiveMix);

          setParamSafe(core, "ParamEyeBallX", clamp(eyeCurX * 0.92 * (1.0 - 0.45 * musicActiveMix) + mEyeX, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamEyeBallY", clamp(eyeCurY * 0.80 * (1.0 - 0.45 * musicActiveMix) + mEyeY, -1.0, 1.0), 1.0);

          const angleX = clamp(headCurX * (26.0 * effFollow) + moodCur.yaw + idleHeadX + mYaw, -30.0, 30.0);
          const angleY = clamp(headCurY * (20.0 * effFollow) + moodCur.pitch + idleHeadY + nudgePitch + mPitch, -30.0, 30.0);
          const angleZ = clamp(
            headCurX * (-3.6 * effFollow)
              + headCurX * headCurY * (-1.4 * effFollow)
              + moodCur.tilt + idleHeadZ + nudgeTilt + mTilt,
            -12.5,
            12.5
          );
          lastAppliedAngleX = angleX;
          lastAppliedAngleY = angleY;
          lastAppliedAngleZ = angleZ;
          setParamSafe(core, "ParamAngleX", angleX, 1.0);
          setParamSafe(core, "ParamAngleY", angleY, 1.0);
          setParamSafe(core, "ParamAngleZ", angleZ, 1.0);

          // Drive Hiyori's real full-body & shoulder physics inputs (PositionX/Y, ShoulderYy, ArmOpen)
          setParamNorm(core, "PositionX", clamp(headCurX * (0.14 * effFollow) + mPosX, -0.55, 0.55));
          setParamNorm(core, "PositionY", clamp(mPosY, -0.55, 0.40));
          setParamNorm(core, "ShoulderYy", clamp(mShoulderY, -0.45, 0.45));
          setParamNorm(core, "ArmOpen", clamp(mArm, 0.0, 0.40));
          setParamNorm(core, "ArmOpen2", clamp(mArm * 0.85, 0.0, 0.35));

          // Gentle natural breathing (softly enriched with rhythmic chest sway while listening).
          breathPhase += dt * (isTier3Idle || activeMood === "sleepy" ? 1.15 : 1.55);
          const baseBreath = (Math.sin(breathPhase) + 1) * 0.5;
          const musicBreath = (Math.sin(musicPhase * 0.5 - 0.4) + 1) * 0.5;
          setParamSafe(core, "ParamBreath", clamp(baseBreath * (1.0 - 0.45 * musicActiveMix) + musicBreath * (0.55 * musicActiveMix), 0.0, 1.0), 1.0);

          // Compute calm, natural VBridger lip-sync across 5 coordinated mouth parameters:
          // Real-time TTS audio lip-sync > paced A/I/U/E/O text viseme queue > soft humming > mood rest.
          let targetMouthOpen = moodCur.mouthOpen;
          let targetJawOpen = moodCur.mouthOpen * 0.36;
          let targetSpeechForm = 0;
          let targetSpeechFunnel = 0;
          let targetSpeechPucker = 0;

          if (liveAudioActive) {
            const ao = clamp(audioMouthOpenY, 0.0, 0.62);
            const af = clamp(audioMouthFormDelta, -0.35, 0.35);
            targetMouthOpen = ao;
            targetJawOpen = ao * 0.48;
            targetSpeechForm = af * 0.95;
            if (af < -0.02) {
              const round = clamp(-af / 0.28, 0.0, 1.0) * Math.min(1.0, ao * 2.2);
              targetSpeechFunnel = round * 0.42;
              targetSpeechPucker = round * 0.34;
            } else {
              targetSpeechPucker = -clamp(af / 0.30, 0.0, 1.0) * 0.18 * Math.min(1.0, ao * 2.2);
            }
          } else {
            // Advance paced syllable queue (~3.4 syllables/sec, closing cleanly on commas & periods,
            // staying calmly closed during silent <think> reasoning before reply words arrive).
            if (curViseme) {
              curVisemeElapsed += dt;
              if (curVisemeElapsed >= curVisemeDuration) {
                curViseme = null;
                curVisemeElapsed = 0;
              }
            }
            if (!curViseme && speechQueue.length > 0) {
              const nextCode = speechQueue.shift();
              curViseme = visemeProfiles[nextCode] || visemeProfiles.e;
              curVisemeElapsed = 0;
              curVisemeDuration = curViseme.dur * (0.94 + Math.random() * 0.12);
            }

            if (curViseme) {
              const tNorm = clamp(curVisemeElapsed / Math.max(0.08, curVisemeDuration), 0.0, 1.0);
              // Soft bell-shaped syllable open->hold->close envelope so lips actually close between syllables.
              const env = Math.pow(Math.sin(tNorm * Math.PI), 0.78);
              targetMouthOpen = curViseme.open * env;
              targetJawOpen = curViseme.jaw * env;
              targetSpeechForm = curViseme.form * env;
              targetSpeechFunnel = curViseme.funnel * env;
              targetSpeechPucker = curViseme.pucker * env;
            } else if (mHumMix > 0.03) {
              const humSyllable = 0.05 + 0.16 * Math.pow((Math.sin(musicPhase * 1.0 + 0.5) + 1) * 0.5, 1.4);
              targetMouthOpen = clamp(moodCur.mouthOpen + humSyllable * mHumMix, 0.0, 0.28);
              targetJawOpen = targetMouthOpen * 0.32;
            }
          }

          const mouthRate = liveAudioActive ? 16.0 : (targetMouthOpen > smoothMouthOpen ? 14.5 : 12.0);
          const mouthAlpha = 1 - Math.exp(-dt * mouthRate);
          smoothMouthOpen += (targetMouthOpen - smoothMouthOpen) * mouthAlpha;
          smoothJawOpen += (targetJawOpen - smoothJawOpen) * mouthAlpha;
          smoothSpeechForm += (targetSpeechForm - smoothSpeechForm) * mouthAlpha;
          smoothSpeechFunnel += (targetSpeechFunnel - smoothSpeechFunnel) * mouthAlpha;
          smoothSpeechPucker += (targetSpeechPucker - smoothSpeechPucker) * mouthAlpha;

          // Smile baseline, soft humming lip shapes (Bar 4), & VBridger facial contours.
          const smileBreath = Math.sin(breathPhase * 0.5) * 0.025;
          const musicSmile = (0.16 + 0.14 * mSavorMix + 0.12 * mHumMix) * groove;
          const humFunnel = mHumMix > 0.04 ? (0.16 + 0.24 * ((Math.sin(musicPhase * 1.5) + 1) * 0.5)) * mHumMix : 0;
          const humPucker = mHumMix > 0.04 ? (0.10 + 0.18 * ((Math.cos(musicPhase) + 1) * 0.5)) * mHumMix : 0;
          setParamSafe(core, "ParamMouthOpenY", clamp(smoothMouthOpen, 0.0, 0.68), 1.0);
          setParamSafe(core, "JawOpen", clamp(smoothJawOpen, 0.0, 0.42), 1.0);
          setParamSafe(core, "ParamMouthForm", clamp(moodCur.smile + smileBreath + smoothSpeechForm + musicSmile + (baseMouthForm - 0.28), -1.0, 1.0), 1.0);
          setParamSafe(core, "CheekPuff", clamp(moodCur.cheekPuff, 0.0, 1.0), 1.0);
          setParamSafe(core, "MouthZ", clamp(moodCur.mouthZ, -1.0, 1.0), 1.0);
          setParamSafe(core, "MouthPressLipOpen", clamp(moodCur.mouthPress, -1.0, 1.0), 1.0);
          setParamSafe(core, "mouthFunnel3", clamp(moodCur.mouthFunnel + smoothSpeechFunnel + humFunnel, 0.0, 1.0), 1.0);
          setParamNorm(core, "mouthPucker", clamp(smoothSpeechPucker + humPucker, -0.45, 0.55));

          // Eyebrow vertical height (with gentle musical accent lift).
          setParamSafe(core, "ParamBrowLY", clamp(moodCur.browLY + mBrow, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamBrowRY", clamp(moodCur.browRY + mBrow, -1.0, 1.0), 1.0);

          // Automatic natural blink + smooth eyes-closed savoring during musical chorus phrases (Bar 3).
          const effectiveEyeCeiling = clamp(moodCur.eyeCeiling * (1.0 - 0.90 * mSavorMix), 0.06, 1.0);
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
            const smoothEye = eyeOpen * eyeOpen * (3 - 2 * eyeOpen) * effectiveEyeCeiling;
            setParamSafe(core, "ParamEyeLOpen", smoothEye, 1.0);
            setParamSafe(core, "ParamEyeROpen", smoothEye, 1.0);
          } else {
            setParamSafe(core, "ParamEyeLOpen", effectiveEyeCeiling, 1.0);
            setParamSafe(core, "ParamEyeROpen", effectiveEyeCeiling, 1.0);
          }
        }

        // Runs AFTER physics.evaluate() so PhysicsSetting15 (Weight=100) cannot wipe out
        // EYESmile, brow angles, blush, star eyes, tears, or twilight shadow veil.
        function onBeforeModelUpdate() {
          if (!currentModel || !currentModel.internalModel || !currentModel.internalModel.coreModel) return;
          const core = currentModel.internalModel.coreModel;
          const musicEyeSmile = activeMood === "gentle" ? (0.18 * musicGrooveLevel + 0.72 * mSavorMix) : 0.0;
          const musicBlush = activeMood === "gentle" ? (0.10 * musicGrooveLevel + 0.26 * mSavorMix) : 0.0;
          const musicBrowAngle = activeMood === "gentle" ? (0.14 * musicGrooveLevel + 0.24 * mSavorMix) : 0.0;
          setParamSafe(core, "EYESmile", clamp(moodCur.eyeSmile + musicEyeSmile, -1.0, 1.0), 1.0);
          setParamSafe(core, "EYESmile2", clamp(moodCur.eyeSmile + musicEyeSmile, -1.0, 1.0), 1.0);
          setParamNorm(core, "EyeSquintL", clamp(0.35 * mSavorMix, 0.0, 0.55));
          setParamNorm(core, "EyeSquintR", clamp(0.35 * mSavorMix, 0.0, 0.55));
          setParamSafe(core, "ParamBrowLAngle", clamp(moodCur.browLA + musicBrowAngle, -1.0, 1.0), 1.0);
          setParamSafe(core, "ParamBrowRAngle", clamp(moodCur.browRA + musicBrowAngle, -1.0, 1.0), 1.0);
          setParamSafe(core, "Param10", clamp(moodCur.blush + musicBlush, 0.0, 1.0), 1.0);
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

        function loadImageAsync(url) {
          return new Promise((resolve, reject) => {
            const img = new Image();
            img.crossOrigin = "anonymous";
            img.onload = () => resolve(img);
            img.onerror = (e) => reject(e);
            img.src = url;
          });
        }

        function disposeSwappedOutfitTextures() {
          for (const tex of swappedOutfitTextures) {
            if (tex) {
              try { tex.destroy(true); } catch (_) {}
            }
          }
          swappedOutfitTextures = [];
        }

        // Instant zero-flicker Live2D texture atlas hot-swap using lightweight outfit UV patches
        // so all 57 Cubism physics stages (sleeves, shirt folds, breathing) deform natively.
        async function applyOutfitInternal(outfitId, celebrate = false) {
          const targetId = String(outfitId || "lavenderPajama");
          activeOutfit = targetId;
          outfitApplyGen += 1;
          const gen = outfitApplyGen;

          if (!currentModel || !originalModelTextures.length) return;

          if (targetId === "lavenderPajama") {
            for (let i = 0; i < originalModelTextures.length; i++) {
              currentModel.textures[i] = originalModelTextures[i];
            }
            disposeSwappedOutfitTextures();
            if (celebrate) {
              window.vesperPet.nudge("wake");
              if (!isMoodLocked) window.vesperPet.setMood("happy", 2400);
            }
            return;
          }

          try {
            const metaUrl = `vesper-companion://outfits/${encodeURIComponent(targetId)}/meta.json`;
            const res = await fetch(metaUrl);
            if (!res.ok) return;
            const meta = await res.json();
            if (gen !== outfitApplyGen || !currentModel) return;

            const patches = Array.isArray(meta?.patches) ? meta.patches : [];
            const loadedPatches = await Promise.all(
              patches.map(async (p) => {
                const imgUrl = `vesper-companion://outfits/${encodeURIComponent(targetId)}/${encodeURIComponent(p.file)}`;
                const img = await loadImageAsync(imgUrl);
                return { ...p, img };
              })
            );
            if (gen !== outfitApplyGen || !currentModel) return;

            const byIndex = new Map();
            for (const p of loadedPatches) {
              const idx = Number(p.textureIndex) || 0;
              if (!byIndex.has(idx)) byIndex.set(idx, []);
              byIndex.get(idx).push(p);
            }

            const prevSwapped = swappedOutfitTextures.slice();
            const nextSwapped = [];

            for (let idx = 0; idx < originalModelTextures.length; idx++) {
              const origTex = originalModelTextures[idx];
              const list = byIndex.get(idx);
              if (!list || !list.length) {
                currentModel.textures[idx] = origTex;
                nextSwapped[idx] = null;
                continue;
              }
              const origSource = origTex?.baseTexture?.resource?.source;
              if (!origSource) {
                currentModel.textures[idx] = origTex;
                nextSwapped[idx] = null;
                continue;
              }
              const cw = origSource.naturalWidth || origSource.width || 4096;
              const ch = origSource.naturalHeight || origSource.height || 4096;
              // Always use a fresh canvas + uncached BaseTexture so PixiJS TextureCache NEVER aliases
              // the new texture to `prevSwapped` (destroying an aliased BaseTexture corrupts WebGL texture bindings).
              const canvas = document.createElement("canvas");
              canvas.width = cw;
              canvas.height = ch;
              const ctx = canvas.getContext("2d");
              ctx.clearRect(0, 0, cw, ch);
              ctx.drawImage(origSource, 0, 0, cw, ch);
              for (const p of list) {
                ctx.save();
                ctx.globalCompositeOperation = "destination-out";
                ctx.drawImage(p.img, p.x, p.y, p.w, p.h);
                ctx.globalCompositeOperation = "source-over";
                ctx.drawImage(p.img, p.x, p.y, p.w, p.h);
                ctx.restore();
              }
              const baseTex = new PIXI.BaseTexture(canvas);
              const newTex = new PIXI.Texture(baseTex);
              currentModel.textures[idx] = newTex;
              nextSwapped[idx] = newTex;
            }

            swappedOutfitTextures = nextSwapped;
            // Dispose previous swapped WebGL textures on the next animation frame after the new textures bind.
            if (prevSwapped.length) {
              requestAnimationFrame(() => {
                for (const oldTex of prevSwapped) {
                  if (oldTex && !swappedOutfitTextures.includes(oldTex)) {
                    try { oldTex.destroy(true); } catch (_) {}
                  }
                }
              });
            }

            if (celebrate) {
              window.vesperPet.nudge("wake");
              if (!isMoodLocked) {
                const mood = targetId === "winterCape" || targetId === "laceBlouse" ? "star" : "happy";
                window.vesperPet.setMood(mood, 2500);
              }
            }
          } catch (_) {}
        }

        async function loadModel(modelUrl) {
          try {
            await waitCoreReady();
            disposeSwappedOutfitTextures();
            originalModelTextures = [];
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
            originalModelTextures = Array.isArray(model.textures) ? model.textures.slice() : [];
            lastFrameTime = performance.now();
            model.internalModel.breath = null;
            model.internalModel.updateFocus = onUpdateFocus;
            model.internalModel.on("beforeModelUpdate", onBeforeModelUpdate);
            app.stage.addChild(model);
            if (hatSprite) {
              app.stage.addChild(hatSprite);
            }
            app.stage.addChild(musicNotesLayer);
            crownDrawableIndices = [];
            layoutModel();
            requestAnimationFrame(() => calibrateCrownDrawables());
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
            if (isStreaming) {
              // Keep lips calmly closed until real spoken reply text arrives (never flap during <think>).
              speechQueue.length = 0;
              curViseme = null;
              curVisemeElapsed = 0;
              idleSeconds = 0;
            } else if (speechQueue.length > 3) {
              // Finish gracefully within ~1s after streaming ends instead of babbling on.
              speechQueue.splice(3);
            }
          },
          enqueueSpeechVisemes(seq) {
            const str = String(seq || "");
            if (!str) return;
            idleSeconds = 0;
            for (let i = 0; i < str.length; i++) {
              const ch = str[i];
              if (visemeProfiles[ch]) {
                speechQueue.push(ch);
              }
            }
            // Cap pending queue at ~10 syllables (~3s) so fast LLM token bursts stay synced to reading pace.
            if (speechQueue.length > 10) {
              speechQueue.splice(0, speechQueue.length - 10);
            }
          },
          pulseSpeech(intensity = 0.8) {
            void intensity;
            if (speechQueue.length < 3) {
              speechQueue.push("e");
            }
            idleSeconds = 0;
          },
          setAudioLipSync(openY, formDelta = 0) {
            const o = Math.max(0, Math.min(0.68, Number(openY) || 0));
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
          },
          setAccessory(name) {
            const next = (name === "santaHat") ? "santaHat" : "none";
            if (activeAccessory !== next) {
              activeAccessory = next;
              layoutModel();
              if (next === "santaHat") {
                ensureHatSprite();
              } else if (hatSprite) {
                hatSprite.visible = false;
              }
            }
          },
          setOutfit(outfitId, celebrate = false) {
            applyOutfitInternal(outfitId, !!celebrate);
          },
          setMusicRhythm(energy, bpm, beatSerial, active, strength = 1.0, tempoNorm = 0.4, punchiness = 0.45, beatStrength = 0.5) {
            musicTargetEnergy = clamp(Number(energy) || 0, 0.0, 1.0);
            const nextBPM = Number(bpm);
            if (isFinite(nextBPM) && nextBPM >= 50 && nextBPM <= 185) {
              musicTargetBPM = nextBPM;
            }
            const nextNorm = Number(tempoNorm);
            if (isFinite(nextNorm)) {
              musicTargetTempoNorm = clamp(nextNorm, 0.0, 1.0);
            }
            const nextPunch = Number(punchiness);
            if (isFinite(nextPunch)) {
              musicTargetPunch = clamp(nextPunch, 0.0, 1.0);
            }
            const serial = Math.floor(Number(beatSerial) || 0);
            if (serial !== musicLastBeatSerial && serial > 0) {
              musicLastBeatSerial = serial;
              if (musicActiveMix > 0.15) {
                const lockPeriod = musicHalfTimeMode ? Math.PI : (Math.PI * 2);
                const halfPeriod = lockPeriod * 0.5;
                let phaseErr = -((((musicPhase % lockPeriod) + lockPeriod + halfPeriod) % lockPeriod) - halfPeriod);
                musicPhaseCorrection = clamp(phaseErr * 0.45, -0.72, 0.72);
                const bs = clamp(Number(beatStrength) || 0.5, 0.0, 1.0);
                musicBeatImpulse = Math.max(musicBeatImpulse, bs * (0.40 + 0.60 * musicTargetPunch));
              }
            }
            musicActive = !!active;
            musicStrength = clamp(Number(strength) || 1.0, 0.3, 1.6);
            if (musicActive) {
              idleSeconds = 0;
            }
          }
        };

        post("booted", {});
      })();
      </script>
    </body>
    </html>
    """
}
