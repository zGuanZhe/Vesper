import Foundation

/// Self-contained offline Live2D WebGL stage served at `vesper-companion://app/stage.html`.
enum CompanionStageTemplate {
    // MARK: - Embedded Self-Contained Live2D Stage

    static let stageHTML = """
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
          antialias: false,
          autoDensity: true,
          autoStart: false,
          resolution: Math.min(window.devicePixelRatio || 2, 2),
          powerPreference: "low-power"
        });
        document.body.appendChild(app.view);

        // Shut down ALL built-in PixiJS requestAnimationFrame tickers so WebKit never spins
        // a 120Hz ProMotion rAF loop; drive Live2D + WebGL from a single setTimeout-paced pump.
        app.ticker.stop();
        if (PIXI.Ticker?.shared) {
          PIXI.Ticker.shared.autoStart = false;
          PIXI.Ticker.shared.stop();
        }
        if (PIXI.Ticker?.system) {
          PIXI.Ticker.system.autoStart = false;
          PIXI.Ticker.system.stop();
        }

        // Extreme adaptive frame-rate pump:
        // - Deep idle (>=30s no input): ~6.7 FPS (150ms) -> 18x fewer draws & IOSurface swaps than 120Hz
        // - Calm desktop breathing: 10 FPS (100ms) -> 12x fewer draws than 120Hz
        // - Active tracking / speech / blink / mood: 24 FPS (41ms, classic anime cadence)
        // - EchoMusic grooving: 24 FPS (41ms)
        // - Faded out / hidden / occluded / screen locked / display asleep: stopped (0.0% CPU, 0 wakeups)
        const DEEP_IDLE_INTERVAL_MS = 150;
        const CALM_INTERVAL_MS = 100;
        const ACTIVE_INTERVAL_MS = 41;
        const GROOVE_INTERVAL_MS = 41;
        let activeFpsUntil = performance.now() + 2500;
        let isStagePaused = false;
        let pumpTimerId = null;
        let lastPumpAt = performance.now();

        function bumpActivity(durationMs = 1200) {
          const until = performance.now() + durationMs;
          if (until > activeFpsUntil) activeFpsUntil = until;
        }

        function currentFrameIntervalMs(now) {
          if (musicActive || musicActiveMix > 0.03) return GROOVE_INTERVAL_MS;
          const wantsActive = isStreaming
            || now < audioLipSyncUntil
            || speechQueue.length > 0
            || curViseme !== null
            || nudgeType !== null
            || blinkProgress >= 0
            || now >= nextBlinkAt - 140
            || activeMood !== "gentle"
            || now < activeFpsUntil;
          if (wantsActive) return ACTIVE_INTERVAL_MS;
          return idleSeconds >= 30 ? DEEP_IDLE_INTERVAL_MS : CALM_INTERVAL_MS;
        }

        function scheduleNextPump(delayMs) {
          if (isStagePaused || pumpTimerId !== null) return;
          pumpTimerId = setTimeout(runStageFrame, delayMs);
        }

        function runStageFrame() {
          pumpTimerId = null;
          if (isStagePaused) return;
          const frameStart = performance.now();
          const dtMs = Math.min(Math.max(frameStart - lastPumpAt, 4), 100);
          lastPumpAt = frameStart;

            if (currentModel) {
            currentModel.update(dtMs);
          }
          updateAccessoryOverlay(dtMs / 1000);
          app.renderer.render(app.stage);

          const elapsed = performance.now() - frameStart;
          const target = currentFrameIntervalMs(frameStart);
          scheduleNextPump(Math.max(8, target - elapsed));
        }

        let paramIndexCache = new Map();
        let paramBoundsCache = new Map();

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
        let musicNoteTextures = null;
        let nextMusicNoteAt = 0;
        let lastCrownStageX = 120;
        let lastCrownStageY = 95;
        let lastHeadOpeningPx = 95;

        // Fast zero-allocation Live2D Cubism4 pipeline state (persistent static VBOs/VAOs,
        // bust-up NDC culling, zero synchronous gl.getParameter stalls, zero-GC physics).
        let fastShaderPrograms = null;
        let activeFastPipeline = null;

        function ensureFastShaders(gl) {
          if (fastShaderPrograms && fastShaderPrograms.gl === gl) return fastShaderPrograms;
          const compile = (type, src) => {
            const sh = gl.createShader(type);
            gl.shaderSource(sh, src);
            gl.compileShader(sh);
            if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
              gl.deleteShader(sh);
              return null;
            }
            return sh;
          };
          const build = (vsSrc, fsSrc, withAlpha) => {
            const vs = compile(gl.VERTEX_SHADER, vsSrc);
            const fs = compile(gl.FRAGMENT_SHADER, fsSrc);
            if (!vs || !fs) return null;
            const prog = gl.createProgram();
            gl.attachShader(prog, vs);
            gl.attachShader(prog, fs);
            gl.bindAttribLocation(prog, 0, "a_position");
            gl.bindAttribLocation(prog, 1, "a_texCoord");
            if (withAlpha) gl.bindAttribLocation(prog, 2, "a_alpha");
            gl.linkProgram(prog);
            gl.deleteShader(vs);
            gl.deleteShader(fs);
            if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
              gl.deleteProgram(prog);
              return null;
            }
            return {
              program: prog,
              uMatrix: gl.getUniformLocation(prog, "u_matrix"),
              uClipMatrix: gl.getUniformLocation(prog, "u_clipMatrix"),
              uBaseColor: gl.getUniformLocation(prog, "u_baseColor"),
              uChannelFlag: gl.getUniformLocation(prog, "u_channelFlag"),
              uMultiplyColor: gl.getUniformLocation(prog, "u_multiplyColor"),
              uScreenColor: gl.getUniformLocation(prog, "u_screenColor"),
              sTex0: gl.getUniformLocation(prog, "s_texture0"),
              sTex1: gl.getUniformLocation(prog, "s_texture1")
            };
          };
          const VS_MASK = "attribute vec4 a_position;attribute vec2 a_texCoord;varying vec2 v_texCoord;varying vec4 v_myPos;uniform mat4 u_clipMatrix;void main(){gl_Position=u_clipMatrix*a_position;v_myPos=gl_Position;v_texCoord=vec2(a_texCoord.x,1.0-a_texCoord.y);}";
          const FS_MASK = "precision mediump float;varying vec2 v_texCoord;varying vec4 v_myPos;uniform vec4 u_baseColor;uniform vec4 u_channelFlag;uniform sampler2D s_texture0;void main(){float isInside=step(u_baseColor.x,v_myPos.x/v_myPos.w)*step(u_baseColor.y,v_myPos.y/v_myPos.w)*step(v_myPos.x/v_myPos.w,u_baseColor.z)*step(v_myPos.y/v_myPos.w,u_baseColor.w);gl_FragColor=u_channelFlag*texture2D(s_texture0,v_texCoord).a*isInside;}";
          const VS_NORM = "attribute vec4 a_position;attribute vec2 a_texCoord;attribute float a_alpha;varying vec2 v_texCoord;varying float v_alpha;uniform mat4 u_matrix;void main(){gl_Position=u_matrix*a_position;v_texCoord=vec2(a_texCoord.x,1.0-a_texCoord.y);v_alpha=a_alpha;}";
          const FS_NORM = "precision mediump float;varying vec2 v_texCoord;varying float v_alpha;uniform vec4 u_baseColor;uniform sampler2D s_texture0;uniform vec4 u_multiplyColor;uniform vec4 u_screenColor;void main(){vec4 tc=texture2D(s_texture0,v_texCoord);tc.rgb=tc.rgb*u_multiplyColor.rgb;tc.rgb=(tc.rgb+u_screenColor.rgb*tc.a)-(tc.rgb*u_screenColor.rgb);gl_FragColor=tc*(u_baseColor*v_alpha);}";
          const VS_CLIP = "attribute vec4 a_position;attribute vec2 a_texCoord;attribute float a_alpha;varying vec2 v_texCoord;varying float v_alpha;varying vec4 v_clipPos;uniform mat4 u_matrix;uniform mat4 u_clipMatrix;void main(){gl_Position=u_matrix*a_position;v_clipPos=u_clipMatrix*a_position;v_texCoord=vec2(a_texCoord.x,1.0-a_texCoord.y);v_alpha=a_alpha;}";
          const FS_CLIP = "precision mediump float;varying vec2 v_texCoord;varying float v_alpha;varying vec4 v_clipPos;uniform vec4 u_baseColor;uniform vec4 u_channelFlag;uniform sampler2D s_texture0;uniform sampler2D s_texture1;uniform vec4 u_multiplyColor;uniform vec4 u_screenColor;void main(){vec4 tc=texture2D(s_texture0,v_texCoord);tc.rgb=tc.rgb*u_multiplyColor.rgb;tc.rgb=(tc.rgb+u_screenColor.rgb*tc.a)-(tc.rgb*u_screenColor.rgb);vec4 col=tc*(u_baseColor*v_alpha);vec4 cm=(1.0-texture2D(s_texture1,v_clipPos.xy/v_clipPos.w))*u_channelFlag;gl_FragColor=col*(cm.r+cm.g+cm.b+cm.a);}";
          const FS_INV  = "precision mediump float;varying vec2 v_texCoord;varying float v_alpha;varying vec4 v_clipPos;uniform vec4 u_baseColor;uniform vec4 u_channelFlag;uniform sampler2D s_texture0;uniform sampler2D s_texture1;uniform vec4 u_multiplyColor;uniform vec4 u_screenColor;void main(){vec4 tc=texture2D(s_texture0,v_texCoord);tc.rgb=tc.rgb*u_multiplyColor.rgb;tc.rgb=(tc.rgb+u_screenColor.rgb*tc.a)-(tc.rgb*u_screenColor.rgb);vec4 col=tc*(u_baseColor*v_alpha);vec4 cm=(1.0-texture2D(s_texture1,v_clipPos.xy/v_clipPos.w))*u_channelFlag;gl_FragColor=col*(1.0-(cm.r+cm.g+cm.b+cm.a));}";

          const mask = build(VS_MASK, FS_MASK, false);
          const normal = build(VS_NORM, FS_NORM, true);
          const masked = build(VS_CLIP, FS_CLIP, true);
          const inverted = build(VS_CLIP, FS_INV, true);
          if (!mask || !normal || !masked || !inverted) return null;

          // Bind constant sampler uniform indices once per shader program.
          gl.useProgram(mask.program);
          gl.uniform1i(mask.sTex0, 0);
          gl.useProgram(normal.program);
          gl.uniform1i(normal.sTex0, 0);
          gl.useProgram(masked.program);
          gl.uniform1i(masked.sTex0, 0);
          gl.uniform1i(masked.sTex1, 1);
          gl.useProgram(inverted.program);
          gl.uniform1i(inverted.sTex0, 0);
          gl.uniform1i(inverted.sTex1, 1);
          gl.useProgram(null);

          fastShaderPrograms = { gl, mask, normal, masked, inverted };
          return fastShaderPrograms;
        }

        function disposeFastCubismPipeline() {
          if (!activeFastPipeline) return;
          const { gl, drawables, batch } = activeFastPipeline;
          if (gl && drawables) {
            const hasVAO = typeof gl.deleteVertexArray === "function";
            for (let i = 0; i < drawables.length; i++) {
              const entry = drawables[i];
              if (!entry) continue;
              if (hasVAO && entry.vao) gl.deleteVertexArray(entry.vao);
              if (entry.posBuf) gl.deleteBuffer(entry.posBuf);
              if (entry.uvBuf) gl.deleteBuffer(entry.uvBuf);
              if (entry.idxBuf) gl.deleteBuffer(entry.idxBuf);
            }
            if (batch) {
              if (hasVAO && batch.vao) gl.deleteVertexArray(batch.vao);
              if (batch.vbo) gl.deleteBuffer(batch.vbo);
              if (batch.ibo) gl.deleteBuffer(batch.ibo);
            }
          }
          activeFastPipeline = null;
        }

        // Replaces Cubism4 SDK's GC-heavy physics evaluator (27k+ Array.slice & 21k+ Float32Array.slice/sec)
        // with a mathematically identical, zero-allocation scalar implementation.
        function patchFastPhysics(physics, coreModel) {
          if (!physics || !physics._physicsRig) return;
          const rig = physics._physicsRig;
          const subRigCount = rig.subRigCount | 0;
          if (subRigCount <= 0) return;

          const settings = rig.settings;
          const allInputs = rig.inputs;
          const allOutputs = rig.outputs;
          const allParticles = rig.particles;
          const prevOuts = physics._previousRigOutputs;
          const curOuts = physics._currentRigOutputs;

          // Resolve all parameter indices once up front and flatten particle scalar arrays.
          const totalParticles = allParticles.length;
          const px = new Float64Array(totalParticles);
          const py = new Float64Array(totalParticles);
          const lpx = new Float64Array(totalParticles);
          const lpy = new Float64Array(totalParticles);
          const vx = new Float64Array(totalParticles);
          const vy = new Float64Array(totalParticles);
          const lgx = new Float64Array(totalParticles);
          const lgy = new Float64Array(totalParticles);
          const pMob = new Float64Array(totalParticles);
          const pDel = new Float64Array(totalParticles);
          const pAcc = new Float64Array(totalParticles);
          const pRad = new Float64Array(totalParticles);

          for (let i = 0; i < totalParticles; i++) {
            const p = allParticles[i];
            px[i] = p.position ? p.position.x : 0;
            py[i] = p.position ? p.position.y : 0;
            lpx[i] = p.lastPosition ? p.lastPosition.x : px[i];
            lpy[i] = p.lastPosition ? p.lastPosition.y : py[i];
            vx[i] = p.velocity ? p.velocity.x : 0;
            vy[i] = p.velocity ? p.velocity.y : 0;
            lgx[i] = p.lastGravity ? p.lastGravity.x : 0;
            lgy[i] = p.lastGravity ? p.lastGravity.y : 1;
            pMob[i] = p.mobility;
            pDel[i] = p.delay;
            pAcc[i] = p.acceleration;
            pRad[i] = p.radius;
          }

          for (let i = 0; i < allInputs.length; i++) {
            const inp = allInputs[i];
            if (inp.sourceParameterIndex === -1 && inp.source?.id) {
              inp.sourceParameterIndex = coreModel.getParameterIndex(inp.source.id);
            }
          }
          for (let i = 0; i < allOutputs.length; i++) {
            const out = allOutputs[i];
            if (out.destinationParameterIndex === -1 && out.destination?.id) {
              out.destinationParameterIndex = coreModel.getParameterIndex(out.destination.id);
            }
          }

          const DEG2RAD = Math.PI / 180;
          const TWO_PI = Math.PI * 2;
          function normParam(val, minV, maxV, normMin, normMax, normDef, reflect) {
            const hi = maxV > minV ? maxV : minV;
            const lo = minV < maxV ? minV : maxV;
            const clamped = val > hi ? hi : (val < lo ? lo : val);
            const mid = lo + (hi - lo) * 0.5;
            const d = clamped - mid;
            let res;
            if (d > 0) {
              const span = hi - mid;
              res = span !== 0 ? d * ((normMax - normDef) / span) + normDef : normDef;
            } else if (d < 0) {
              const span = lo - mid;
              res = span !== 0 ? d * ((normMin - normDef) / span) + normDef : normDef;
            } else {
              res = normDef;
            }
            return reflect ? res : -res;
          }

          function dirToRad(ax, ay, bx, by) {
            let r = Math.atan2(by, bx) - Math.atan2(ay, ax);
            if (r < -Math.PI) r += TWO_PI;
            else if (r > Math.PI) r -= TWO_PI;
            return r;
          }

          physics.evaluate = function fastPhysicsEvaluate(model, deltaTime) {
            if (deltaTime <= 0) return;
            this._currentRemainTime += deltaTime;
            if (this._currentRemainTime > 5) this._currentRemainTime = 0;

            const params = model.getModel().parameters;
            const values = params.values;
            const maxVals = params.maximumValues;
            const minVals = params.minimumValues;
            const paramCount = values.length;

            let caches = this._parameterCaches;
            if (!caches || caches.length < paramCount) {
              caches = new Float32Array(paramCount);
              this._parameterCaches = caches;
            }
            let inCaches = this._parameterInputCaches;
            if (!inCaches || inCaches.length < paramCount) {
              inCaches = new Float32Array(paramCount);
              for (let k = 0; k < paramCount; k++) inCaches[k] = values[k];
              this._parameterInputCaches = inCaches;
            }

            const stepDt = rig.fps > 0 ? (1 / rig.fps) : deltaTime;
            const windX = this._options.wind.x;
            const windY = this._options.wind.y;
            const gravX = this._options.gravity.x;
            const gravY = this._options.gravity.y;

            let subSteps = 0;
            while (this._currentRemainTime >= stepDt) {
              if (++subSteps > 12) {
                this._currentRemainTime = 0;
                break;
              }
              for (let s = 0; s < subRigCount; s++) {
                const oc = settings[s].outputCount;
                const prevArr = prevOuts[s].outputs;
                const curArr = curOuts[s].outputs;
                for (let e = 0; e < oc; e++) prevArr[e] = curArr[e];
              }

              const weight = stepDt / this._currentRemainTime;
              const invWeight = 1 - weight;
              for (let k = 0; k < paramCount; k++) {
                const blended = inCaches[k] * invWeight + values[k] * weight;
                caches[k] = blended;
                inCaches[k] = blended;
              }

              for (let s = 0; s < subRigCount; s++) {
                const st = settings[s];
                const np = st.normalizationPosition;
                const na = st.normalizationAngle;
                const baseIn = st.baseInputIndex;
                const inCount = st.inputCount;
                let tx = 0;
                let ty = 0;
                let ang = 0;

                for (let e = 0; e < inCount; e++) {
                  const inp = allInputs[baseIn + e];
                  const idx = inp.sourceParameterIndex;
                  if (idx < 0) continue;
                  const w = inp.weight * 0.01;
                  const t = inp.type;
                  if (t === 0) {
                    tx += normParam(caches[idx], minVals[idx], maxVals[idx], np.minimum, np.maximum, np.defalut, inp.reflect) * w;
                  } else if (t === 1) {
                    ty += normParam(caches[idx], minVals[idx], maxVals[idx], np.minimum, np.maximum, np.defalut, inp.reflect) * w;
                  } else {
                    ang += normParam(caches[idx], minVals[idx], maxVals[idx], na.minimum, na.maximum, na.defalut, inp.reflect) * w;
                  }
                }

                const radNeg = -ang * DEG2RAD;
                const cNeg = Math.cos(radNeg);
                const sNeg = Math.sin(radNeg);
                tx = tx * cNeg - ty * sNeg;
                ty = tx * sNeg + ty * cNeg;

                // Zero-allocation scalar equivalent of CubismPhysics Dt(..., airResistance = 5).
                const baseP = st.baseParticleIndex;
                const pCount = st.particleCount;
                const thresh = 0.001 * np.maximum;
                px[baseP] = tx;
                py[baseP] = ty;

                const dirRad = ang * DEG2RAD;
                let dx = Math.sin(dirRad);
                let dy = Math.cos(dirRad);
                const dLen = Math.hypot(dx, dy);
                if (dLen > 0) { dx /= dLen; dy /= dLen; }

                for (let y = 1; y < pCount; y++) {
                  const pi = baseP + y;
                  const prevI = pi - 1;
                  const acc = pAcc[pi];
                  const fx = dx * acc + windX;
                  const fy = dy * acc + windY;
                  const curX = px[pi];
                  const curY = py[pi];
                  lpx[pi] = curX;
                  lpy[pi] = curY;

                  const delayScale = pDel[pi] * stepDt * 30;
                  let rx = curX - px[prevI];
                  let ry = curY - py[prevI];
                  const u = dirToRad(lgx[pi], lgy[pi], dx, dy) * 0.2;
                  const cu = Math.cos(u);
                  const su = Math.sin(u);
                  rx = cu * rx - ry * su;
                  ry = su * rx + ry * cu;

                  let nx = px[prevI] + rx + vx[pi] * delayScale + fx * delayScale * delayScale;
                  let ny = py[prevI] + ry + vy[pi] * delayScale + fy * delayScale * delayScale;

                  let sx = nx - px[prevI];
                  let sy = ny - py[prevI];
                  const sLen = Math.hypot(sx, sy);
                  if (sLen > 0) {
                    const invS = pRad[pi] / sLen;
                    nx = px[prevI] + sx * invS;
                    ny = py[prevI] + sy * invS;
                  }
                  if (Math.abs(nx) < thresh) nx = 0;

                  px[pi] = nx;
                  py[pi] = ny;
                  if (delayScale !== 0) {
                    const invH = pMob[pi] / delayScale;
                    vx[pi] = (nx - lpx[pi]) * invH;
                    vy[pi] = (ny - lpy[pi]) * invH;
                  }
                  lgx[pi] = dx;
                  lgy[pi] = dy;
                }

                const baseOut = st.baseOutputIndex;
                const outCount = st.outputCount;
                const curArr = curOuts[s].outputs;
                for (let e = 0; e < outCount; e++) {
                  const out = allOutputs[baseOut + e];
                  const vi = out.vertexIndex;
                  const destIdx = out.destinationParameterIndex;
                  if (destIdx < 0 || vi < 1 || vi >= pCount) continue;

                  const pi = baseP + vi;
                  const rx = px[pi] - px[pi - 1];
                  const ry = py[pi] - py[pi - 1];
                  let outVal;
                  let scale;
                  const ot = out.type;
                  if (ot === 0) {
                    outVal = out.reflect ? -rx : rx;
                    scale = out.translationScale.x;
                  } else if (ot === 1) {
                    outVal = out.reflect ? -ry : ry;
                    scale = out.translationScale.y;
                  } else {
                    const pdx = vi >= 2 ? (px[pi - 1] - px[pi - 2]) : -gravX;
                    const pdy = vi >= 2 ? (py[pi - 1] - py[pi - 2]) : -gravY;
                    outVal = dirToRad(pdx, pdy, rx, ry);
                    if (out.reflect) outVal = -outVal;
                    scale = out.angleScale;
                  }
                  curArr[e] = outVal;

                  let scaled = outVal * scale;
                  const lo = minVals[destIdx];
                  const hi = maxVals[destIdx];
                  if (scaled < lo) scaled = lo;
                  else if (scaled > hi) scaled = hi;
                  const ow = out.weight * 0.01;
                  caches[destIdx] = ow >= 1 ? scaled : (caches[destIdx] * (1 - ow) + scaled * ow);
                }
              }
              this._currentRemainTime -= stepDt;
            }

            // Direct zero-allocation output interpolation back into model parameter values.
            const alpha = this._currentRemainTime / stepDt;
            const invAlpha = 1 - alpha;
            for (let s = 0; s < subRigCount; s++) {
              const st = settings[s];
              const baseOut = st.baseOutputIndex;
              const outCount = st.outputCount;
              const prevArr = prevOuts[s].outputs;
              const curArr = curOuts[s].outputs;
              for (let e = 0; e < outCount; e++) {
                const out = allOutputs[baseOut + e];
                const destIdx = out.destinationParameterIndex;
                if (destIdx < 0) continue;
                const interpVal = prevArr[e] * invAlpha + curArr[e] * alpha;
                const ot = out.type;
                const scale = ot === 0 ? out.translationScale.x : (ot === 1 ? out.translationScale.y : out.angleScale);
                let scaled = interpVal * scale;
                const lo = minVals[destIdx];
                const hi = maxVals[destIdx];
                if (scaled < lo) scaled = lo;
                else if (scaled > hi) scaled = hi;
                const ow = out.weight * 0.01;
                values[destIdx] = ow >= 1 ? scaled : (values[destIdx] * (1 - ow) + scaled * ow);
              }
            }
          };
        }

        // Replaces Cubism4 WebGL renderer's per-drawable bufferData/useProgram(null)/saveProfile IPC storms
        // with persistent static VBOs/VAOs, bust-up NDC culling, and deduplicated WebGL state tracking.
        function patchFastRenderer(model) {
          const internal = model?.internalModel;
          const renderer = internal?.renderer;
          const coreModel = internal?.coreModel;
          const gl = app.renderer?.gl;
          if (!renderer || !coreModel || !gl) return;

          const shaders = ensureFastShaders(gl);
          if (!shaders) return;

          const rawDrawables = coreModel.getModel()?.drawables;
          if (!rawDrawables) return;

          const drawableCount = rawDrawables.count | 0;
          const hasVAO = typeof gl.createVertexArray === "function";
          const drawableCache = new Array(drawableCount);
          const posDirty = new Uint8Array(drawableCount);
          posDirty.fill(1);
          const aabbInit = new Uint8Array(drawableCount);
          const minXs = new Float32Array(drawableCount);
          const maxXs = new Float32Array(drawableCount);
          const minYs = new Float32Array(drawableCount);
          const maxYs = new Float32Array(drawableCount);
          const visibleOnScreen = new Uint8Array(drawableCount);
          const activeMaskContexts = [];
          const sortedIndices = new Int32Array(drawableCount);

          // Single streaming interleaved VBO/IBO/VAO for batched main-pass rendering
          // (merges ~200 separate drawElements & bufferSubData IPC calls into ~10-20 batched draws).
          let batchVertCap = 24576;
          let batchIdxCap = 98304;
          let batchVerts = new Float32Array(batchVertCap * 5);
          let batchIndices = new Uint16Array(batchIdxCap);
          const batchVbo = gl.createBuffer();
          const batchIbo = gl.createBuffer();
          const batchVao = hasVAO ? gl.createVertexArray() : null;
          if (batchVao) gl.bindVertexArray(batchVao);
          gl.bindBuffer(gl.ARRAY_BUFFER, batchVbo);
          gl.bufferData(gl.ARRAY_BUFFER, batchVerts.byteLength, gl.STREAM_DRAW);
          gl.enableVertexAttribArray(0);
          gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 20, 0);
          gl.enableVertexAttribArray(1);
          gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 8);
          gl.enableVertexAttribArray(2);
          gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 20, 16);
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, batchIbo);
          gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, batchIndices.byteLength, gl.STREAM_DRAW);
          if (batchVao) gl.bindVertexArray(null);
          const drawCmds = [];

          activeFastPipeline = { gl, drawables: drawableCache, batch: { vao: batchVao, vbo: batchVbo, ibo: batchIbo } };

          function getOrCreateEntry(d) {
            let entry = drawableCache[d];
            if (entry) return entry;
            const verts = rawDrawables.vertexPositions[d];
            const uvs = rawDrawables.vertexUvs[d];
            const indices = rawDrawables.indices[d];

            const posBuf = gl.createBuffer();
            const uvBuf = gl.createBuffer();
            const idxBuf = gl.createBuffer();
            const vao = hasVAO ? gl.createVertexArray() : null;

            if (vao) gl.bindVertexArray(vao);

            gl.bindBuffer(gl.ARRAY_BUFFER, posBuf);
            gl.bufferData(gl.ARRAY_BUFFER, verts, gl.DYNAMIC_DRAW);
            gl.enableVertexAttribArray(0);
            gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);

            gl.bindBuffer(gl.ARRAY_BUFFER, uvBuf);
            gl.bufferData(gl.ARRAY_BUFFER, uvs, gl.STATIC_DRAW);
            gl.enableVertexAttribArray(1);
            gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 0, 0);

            gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, idxBuf);
            gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);

            if (vao) gl.bindVertexArray(null);

            entry = { posBuf, uvBuf, idxBuf, vao, posBytes: verts.byteLength };
            drawableCache[d] = entry;
            posDirty[d] = 0;
            return entry;
          }

          function bindDrawableGeometry(d, entry) {
            if (entry.vao) {
              gl.bindVertexArray(entry.vao);
              if (posDirty[d]) {
                const verts = rawDrawables.vertexPositions[d];
                gl.bindBuffer(gl.ARRAY_BUFFER, entry.posBuf);
                gl.bufferSubData(gl.ARRAY_BUFFER, 0, verts);
                posDirty[d] = 0;
              }
            } else {
              gl.bindBuffer(gl.ARRAY_BUFFER, entry.posBuf);
              if (posDirty[d]) {
                gl.bufferSubData(gl.ARRAY_BUFFER, 0, rawDrawables.vertexPositions[d]);
                posDirty[d] = 0;
              }
              gl.enableVertexAttribArray(0);
              gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
              gl.bindBuffer(gl.ARRAY_BUFFER, entry.uvBuf);
              gl.enableVertexAttribArray(1);
              gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 0, 0);
              gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, entry.idxBuf);
            }
          }

          function layoutActiveMasks(cm, list) {
            const count = list.length;
            const texCount = cm._renderTextureCount || 1;
            const maxPerChan = texCount <= 1 ? 9 : 8;
            const maxTotal = texCount <= 1 ? 36 : 32 * texCount;
            if (count <= 0 || count > maxTotal) {
              for (let i = 0; i < count; i++) {
                const c = list[i];
                c._layoutChannelNo = 0;
                c._layoutBounds.x = 0;
                c._layoutBounds.y = 0;
                c._layoutBounds.width = 1;
                c._layoutBounds.height = 1;
                c._bufferIndex = 0;
              }
              return;
            }
            const div = Math.floor(count / texCount);
            const mod = count % texCount;
            const basePerCh = Math.floor(div / 4);
            const remCh = div % 4;
            let cursor = 0;
            for (let t = 0; t < texCount; t++) {
              for (let ch = 0; ch < 4; ch++) {
                let u = basePerCh + (ch < remCh ? 1 : 0);
                if (u < maxPerChan && ch === (remCh + 1 >= 4 ? 0 : remCh + 1) && t < mod) {
                  u += 1;
                }
                if (u === 0) continue;
                if (u === 1) {
                  const c = list[cursor++];
                  c._layoutChannelNo = ch;
                  c._bufferIndex = t;
                  c._layoutBounds.x = 0;
                  c._layoutBounds.y = 0;
                  c._layoutBounds.width = 1;
                  c._layoutBounds.height = 1;
                } else if (u === 2) {
                  for (let k = 0; k < u; k++) {
                    const c = list[cursor++];
                    c._layoutChannelNo = ch;
                    c._bufferIndex = t;
                    c._layoutBounds.x = 0.5 * (k % 2);
                    c._layoutBounds.y = 0;
                    c._layoutBounds.width = 0.5;
                    c._layoutBounds.height = 1;
                  }
                } else if (u <= 4) {
                  for (let k = 0; k < u; k++) {
                    const c = list[cursor++];
                    c._layoutChannelNo = ch;
                    c._bufferIndex = t;
                    c._layoutBounds.x = 0.5 * (k % 2);
                    c._layoutBounds.y = 0.5 * Math.floor(k / 2);
                    c._layoutBounds.width = 0.5;
                    c._layoutBounds.height = 0.5;
                  }
                } else {
                  const inv3 = 1 / 3;
                  for (let k = 0; k < u; k++) {
                    const c = list[cursor++];
                    c._layoutChannelNo = ch;
                    c._bufferIndex = t;
                    c._layoutBounds.x = inv3 * (k % 3);
                    c._layoutBounds.y = inv3 * Math.floor(k / 3);
                    c._layoutBounds.width = inv3;
                    c._layoutBounds.height = inv3;
                  }
                }
              }
            }
          }

          // Eliminate the 23 synchronous gl.getParameter() IPC stalls per frame.
          renderer.saveProfile = function () {};
          renderer.restoreProfile = function () {
            if (hasVAO) {
              gl.bindVertexArray(null);
            } else {
              gl.disableVertexAttribArray(2);
            }
            gl.useProgram(null);
            gl.bindBuffer(gl.ARRAY_BUFFER, null);
            gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);
            gl.activeTexture(gl.TEXTURE0);
            gl.disable(gl.CULL_FACE);
            gl.frontFace(gl.CCW);
            gl.colorMask(true, true, true, true);
            if (app.renderer.shader) app.renderer.shader.reset();
            if (app.renderer.geometry) app.renderer.geometry.reset();
          };

          // Override internalModel.draw(gl) to avoid the synchronous gl.getParameter(FRAMEBUFFER_BINDING) call.
          let targetFbo = null;
          let targetVp = [0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight];
          internal.draw = function fastInternalDraw(ctxGl) {
            const e = this.drawingMatrix;
            const mvp = renderer._mvpMatrix4x4.getArray();
            mvp[0] = e.a;  mvp[1] = e.b;  mvp[2] = 0; mvp[3] = 0;
            mvp[4] = -e.c; mvp[5] = -e.d; mvp[6] = 0; mvp[7] = 0;
            mvp[8] = 0;    mvp[9] = 0;    mvp[10] = 1; mvp[11] = 0;
            mvp[12] = e.tx; mvp[13] = e.ty; mvp[14] = 0; mvp[15] = 1;
            const curFboObj = app.renderer.framebuffer?.current;
            targetFbo = curFboObj?.glFramebuffers?.[app.renderer.CONTEXT_UID]?.framebuffer || null;
            targetVp = this.viewport || [0, 0, ctxGl.drawingBufferWidth, ctxGl.drawingBufferHeight];
            renderer.setRenderState(targetFbo, targetVp);
            renderer.drawModel();
          };

          let prevActiveMaskCount = -1;

          renderer.doDrawModel = function fastDoDrawModel() {
            const mvp = this._mvpMatrix4x4.getArray();
            const m0 = mvp[0], m1 = mvp[1], m4 = mvp[4], m5 = mvp[5], m12 = mvp[12], m13 = mvp[13];
            const dynFlags = rawDrawables.dynamicFlags;
            const constFlags = rawDrawables.constantFlags;
            const opacities = rawDrawables.opacities;
            const indexCounts = rawDrawables.indexCounts;
            const vertexCounts = rawDrawables.vertexCounts;
            const texIndices = rawDrawables.textureIndices;
            const mulColors = rawDrawables.multiplyColors;
            const scrColors = rawDrawables.screenColors;
            const renderOrders = rawDrawables.renderOrders;
            const textures = this._textures;
            const cm = this._clippingManager;
            const drawMasks = cm ? cm.getClippingContextListForDraw() : null;

            // 1. Update dirty flags, per-drawable model-space AABBs, bust-up NDC visibility, and render order.
            const NDC_LIMIT = 1.18;
            for (let d = 0; d < drawableCount; d++) {
              sortedIndices[renderOrders[d]] = d;
              const df = dynFlags[d];
              const moved = (df & 32) !== 0;
              if (moved) posDirty[d] = 1;

              if ((df & 1) === 0 || opacities[d] <= 0.001 || indexCounts[d] <= 0) {
                visibleOnScreen[d] = 0;
                continue;
              }

              if (moved || aabbInit[d] === 0) {
                const verts = rawDrawables.vertexPositions[d];
                const len2 = (vertexCounts[d] | 0) * 2;
                let lx = Infinity, hx = -Infinity, ly = Infinity, hy = -Infinity;
                for (let k = 0; k < len2; k += 2) {
                  const vx = verts[k];
                  const vy = verts[k + 1];
                  if (vx < lx) lx = vx;
                  if (vx > hx) hx = vx;
                  if (vy < ly) ly = vy;
                  if (vy > hy) hy = vy;
                }
                minXs[d] = lx; maxXs[d] = hx; minYs[d] = ly; maxYs[d] = hy;
                aabbInit[d] = 1;
              }

              const lx = minXs[d], hx = maxXs[d], ly = minYs[d], hy = maxYs[d];
              // Project AABB to NDC (exact even under arbitrary affine transforms).
              const x0 = m0 * lx, x1 = m0 * hx;
              const y0 = m4 * ly, y1 = m4 * hy;
              const ndcMinX = (x0 < x1 ? x0 : x1) + (y0 < y1 ? y0 : y1) + m12;
              const ndcMaxX = (x0 > x1 ? x0 : x1) + (y0 > y1 ? y0 : y1) + m12;
              const u0 = m1 * lx, u1 = m1 * hx;
              const v0 = m5 * ly, v1 = m5 * hy;
              const ndcMinY = (u0 < u1 ? u0 : u1) + (v0 < v1 ? v0 : v1) + m13;
              const ndcMaxY = (u0 > u1 ? u0 : u1) + (v0 > v1 ? v0 : v1) + m13;

              visibleOnScreen[d] = (ndcMaxX >= -NDC_LIMIT && ndcMinX <= NDC_LIMIT && ndcMaxY >= -NDC_LIMIT && ndcMinY <= NDC_LIMIT) ? 1 : 0;
            }

            gl.disable(gl.SCISSOR_TEST);
            gl.disable(gl.STENCIL_TEST);
            gl.disable(gl.DEPTH_TEST);
            gl.enable(gl.BLEND);
            gl.colorMask(true, true, true, true);
            gl.frontFace(gl.CCW);

            let curProg = null;
            let curTex0 = null;
            let curTex1 = null;
            let curCull = -1;
            let curBlend = -1;

            // 2. Render ONLY on-screen active clipping masks into the 256x256 FBO.
            if (cm && !this.isUsingHighPrecisionMask()) {
              cm._currentFrameNo++;
              activeMaskContexts.length = 0;
              const maskList = cm._clippingContextListForMask;
              let anyMaskChanged = false;

              for (let i = 0; i < maskList.length; i++) {
                const ctx = maskList[i];
                const clippedList = ctx._clippedDrawableIndexList;
                let bx0 = Infinity, by0 = Infinity, bx1 = -Infinity, by1 = -Infinity;
                let hasVisibleClipped = false;
                for (let k = 0; k < clippedList.length; k++) {
                  const cd = clippedList[k];
                  if (visibleOnScreen[cd] === 0) continue;
                  hasVisibleClipped = true;
                  if (minXs[cd] < bx0) bx0 = minXs[cd];
                  if (minYs[cd] < by0) by0 = minYs[cd];
                  if (maxXs[cd] > bx1) bx1 = maxXs[cd];
                  if (maxYs[cd] > by1) by1 = maxYs[cd];
                }
                if (hasVisibleClipped) {
                  ctx._isUsing = true;
                  const newW = bx1 - bx0;
                  const newH = by1 - by0;
                  const r = ctx._allClippedDrawRect;
                  if (Math.abs(r.x - bx0) > 1e-4 || Math.abs(r.y - by0) > 1e-4 || Math.abs(r.width - newW) > 1e-4 || Math.abs(r.height - newH) > 1e-4) {
                    anyMaskChanged = true;
                  }
                  r.x = bx0;
                  r.y = by0;
                  r.width = newW;
                  r.height = newH;
                  activeMaskContexts.push(ctx);
                  if (!anyMaskChanged) {
                    const idList = ctx._clippingIdList;
                    for (let r = 0; r < ctx._clippingIdCount; r++) {
                      if ((dynFlags[idList[r]] & 32) !== 0) {
                        anyMaskChanged = true;
                        break;
                      }
                    }
                  }
                } else {
                  ctx._isUsing = false;
                }
              }

              const activeCount = activeMaskContexts.length;
              if (activeCount > 0) {
                layoutActiveMasks(cm, activeMaskContexts);
                const forceRedrawMasks = anyMaskChanged || (activeCount !== prevActiveMaskCount);
                prevActiveMaskCount = activeCount;

                const maskSize = cm._clippingMaskBufferSize;
                const fbos = cm.getMaskRenderTexture();
                const tmpRect = cm._tmpBoundsOnModel;
                const tmpMat = cm._tmpMatrix;

                let boundMaskFbo = null;
                const clearedFbo = [];

                for (let i = 0; i < activeCount; i++) {
                  const ctx = activeMaskContexts[i];
                  const r = ctx._allClippedDrawRect;
                  const lb = ctx._layoutBounds;
                  tmpRect.setRect(r);
                  tmpRect.expand(r.width * 0.05, r.height * 0.05);
                  const sx = tmpRect.width > 1e-6 ? (lb.width / tmpRect.width) : 1;
                  const sy = tmpRect.height > 1e-6 ? (lb.height / tmpRect.height) : 1;

                  tmpMat.loadIdentity();
                  tmpMat.translateRelative(-1, -1);
                  tmpMat.scaleRelative(2, 2);
                  tmpMat.translateRelative(lb.x, lb.y);
                  tmpMat.scaleRelative(sx, sy);
                  tmpMat.translateRelative(-tmpRect.x, -tmpRect.y);
                  ctx._matrixForMask.setMatrix(tmpMat.getArray());

                  tmpMat.loadIdentity();
                  tmpMat.translateRelative(lb.x, lb.y);
                  tmpMat.scaleRelative(sx, sy);
                  tmpMat.translateRelative(-tmpRect.x, -tmpRect.y);
                  ctx._matrixForDraw.setMatrix(tmpMat.getArray());

                  if (!forceRedrawMasks) continue;

                  const fboIdx = ctx._bufferIndex;
                  const fbo = fbos[fboIdx];
                  if (boundMaskFbo !== fbo) {
                    if (boundMaskFbo === null) {
                      gl.viewport(0, 0, maskSize, maskSize);
                    }
                    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
                    boundMaskFbo = fbo;
                  }
                  if (!clearedFbo[fboIdx]) {
                    gl.clearColor(1, 1, 1, 1);
                    gl.clear(gl.COLOR_BUFFER_BIT);
                    clearedFbo[fboIdx] = true;
                  }

                  const sh = shaders.mask;
                  if (curProg !== sh.program) {
                    gl.useProgram(sh.program);
                    curProg = sh.program;
                  }
                  if (curBlend !== 3) {
                    gl.blendFuncSeparate(gl.ZERO, gl.ONE_MINUS_SRC_COLOR, gl.ZERO, gl.ONE_MINUS_SRC_ALPHA);
                    curBlend = 3;
                  }
                  const chCol = cm.getChannelFlagAsColor(ctx._layoutChannelNo);
                  gl.uniform4f(sh.uChannelFlag, chCol.R, chCol.G, chCol.B, chCol.A);
                  gl.uniformMatrix4fv(sh.uClipMatrix, false, ctx._matrixForMask.getArray());
                  gl.uniform4f(sh.uBaseColor, 2 * lb.x - 1, 2 * lb.y - 1, 2 * lb.getRight() - 1, 2 * lb.getBottom() - 1);

                  const idList = ctx._clippingIdList;
                  for (let k = 0; k < ctx._clippingIdCount; k++) {
                    const md = idList[k];
                    const idxCount = indexCounts[md];
                    if (idxCount <= 0) continue;
                    const wantCull = (constFlags[md] & 4) === 0 ? 1 : 0;
                    if (wantCull !== curCull) {
                      wantCull ? gl.enable(gl.CULL_FACE) : gl.disable(gl.CULL_FACE);
                      curCull = wantCull;
                    }
                    const tex = textures[texIndices[md]] || null;
                    if (tex !== curTex0) {
                      gl.activeTexture(gl.TEXTURE0);
                      gl.bindTexture(gl.TEXTURE_2D, tex);
                      curTex0 = tex;
                    }
                    const entry = getOrCreateEntry(md);
                    bindDrawableGeometry(md, entry);
                    gl.drawElements(gl.TRIANGLES, idxCount, gl.UNSIGNED_SHORT, 0);
                  }
                }

                if (boundMaskFbo !== null) {
                  gl.bindFramebuffer(gl.FRAMEBUFFER, targetFbo);
                  gl.viewport(targetVp[0], targetVp[1], targetVp[2], targetVp[3]);
                }
              } else {
                prevActiveMaskCount = 0;
              }
            }

            // 3. Main bust-up visible drawable pass with streaming draw-call batching.
            const modelCol = this._modelColor;
            const premul = this._isPremultipliedAlpha;
            const bA = modelCol.A;
            const bR = premul ? modelCol.R * bA : modelCol.R;
            const bG = premul ? modelCol.G * bA : modelCol.G;
            const bB = premul ? modelCol.B * bA : modelCol.B;
            const maskColorBuffers = cm ? cm.getColorBuffer() : null;
            const shaderArr = [shaders.normal, shaders.masked, shaders.inverted];
            let mvpSent = [false, false, false];
            let lastMaskCtx = null;
            let lastMulR = NaN, lastMulG = NaN, lastMulB = NaN, lastMulA = NaN;
            let lastScrR = NaN, lastScrG = NaN, lastScrB = NaN, lastScrA = NaN;

            let vCount = 0;
            let iCount = 0;
            let cmdCount = 0;

            function flushMainBatch() {
              if (cmdCount === 0) return;
              if (batchVao) {
                gl.bindVertexArray(batchVao);
                gl.bindBuffer(gl.ARRAY_BUFFER, batchVbo);
                gl.bufferSubData(gl.ARRAY_BUFFER, 0, batchVerts.subarray(0, vCount * 5));
                gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, batchIbo);
                gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, batchIndices.subarray(0, iCount));
              } else {
                gl.bindBuffer(gl.ARRAY_BUFFER, batchVbo);
                gl.bufferSubData(gl.ARRAY_BUFFER, 0, batchVerts.subarray(0, vCount * 5));
                gl.enableVertexAttribArray(0);
                gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 20, 0);
                gl.enableVertexAttribArray(1);
                gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 8);
                gl.enableVertexAttribArray(2);
                gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 20, 16);
                gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, batchIbo);
                gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, batchIndices.subarray(0, iCount));
              }

              for (let c = 0; c < cmdCount; c++) {
                const cmd = drawCmds[c];
                const sh = shaderArr[cmd.shIdx];
                if (curProg !== sh.program) {
                  gl.useProgram(sh.program);
                  curProg = sh.program;
                  lastMulR = NaN;
                  lastScrR = NaN;
                  lastMaskCtx = null;
                  if (!mvpSent[cmd.shIdx]) {
                    gl.uniformMatrix4fv(sh.uMatrix, false, mvp);
                    gl.uniform4f(sh.uBaseColor, bR, bG, bB, bA);
                    mvpSent[cmd.shIdx] = true;
                  }
                }

                if (cmd.blend !== curBlend) {
                  if (cmd.blend === 0) {
                    gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
                  } else if (cmd.blend === 1) {
                    gl.blendFuncSeparate(gl.ONE, gl.ONE, gl.ZERO, gl.ONE);
                  } else {
                    gl.blendFuncSeparate(gl.DST_COLOR, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE);
                  }
                  curBlend = cmd.blend;
                }

                if (cmd.cull !== curCull) {
                  cmd.cull ? gl.enable(gl.CULL_FACE) : gl.disable(gl.CULL_FACE);
                  curCull = cmd.cull;
                }

                if (cmd.shIdx !== 0 && cmd.maskCtx !== lastMaskCtx) {
                  const maskTex = maskColorBuffers[cmd.maskCtx._bufferIndex];
                  if (maskTex !== curTex1) {
                    gl.activeTexture(gl.TEXTURE1);
                    gl.bindTexture(gl.TEXTURE_2D, maskTex);
                    curTex1 = maskTex;
                  }
                  gl.uniformMatrix4fv(sh.uClipMatrix, false, cmd.maskCtx._matrixForDraw.getArray());
                  const chCol = cm.getChannelFlagAsColor(cmd.maskCtx._layoutChannelNo);
                  gl.uniform4f(sh.uChannelFlag, chCol.R, chCol.G, chCol.B, chCol.A);
                  lastMaskCtx = cmd.maskCtx;
                }

                if (cmd.tex !== curTex0) {
                  gl.activeTexture(gl.TEXTURE0);
                  gl.bindTexture(gl.TEXTURE_2D, cmd.tex);
                  curTex0 = cmd.tex;
                }

                if (cmd.mR !== lastMulR || cmd.mG !== lastMulG || cmd.mB !== lastMulB || cmd.mA !== lastMulA) {
                  gl.uniform4f(sh.uMultiplyColor, cmd.mR, cmd.mG, cmd.mB, cmd.mA);
                  lastMulR = cmd.mR; lastMulG = cmd.mG; lastMulB = cmd.mB; lastMulA = cmd.mA;
                }

                if (cmd.sR !== lastScrR || cmd.sG !== lastScrG || cmd.sB !== lastScrB || cmd.sA !== lastScrA) {
                  gl.uniform4f(sh.uScreenColor, cmd.sR, cmd.sG, cmd.sB, cmd.sA);
                  lastScrR = cmd.sR; lastScrG = cmd.sG; lastScrB = cmd.sB; lastScrA = cmd.sA;
                }

                gl.drawElements(gl.TRIANGLES, cmd.count, gl.UNSIGNED_SHORT, cmd.start * 2);
              }

              vCount = 0;
              iCount = 0;
              cmdCount = 0;
            }

            for (let i = 0; i < drawableCount; i++) {
              const d = sortedIndices[i];
              if (visibleOnScreen[d] === 0) continue;

              const vc = vertexCounts[d] | 0;
              const ic = indexCounts[d] | 0;
              if (vc <= 0 || ic <= 0) continue;

              if (vCount + vc > 65535) {
                flushMainBatch();
              }

              if (vCount + vc > batchVertCap) {
                while (batchVertCap < vCount + vc) batchVertCap = Math.min(65535, batchVertCap * 2);
                const nextV = new Float32Array(batchVertCap * 5);
                nextV.set(batchVerts.subarray(0, vCount * 5));
                batchVerts = nextV;
                gl.bindBuffer(gl.ARRAY_BUFFER, batchVbo);
                gl.bufferData(gl.ARRAY_BUFFER, batchVerts.byteLength, gl.STREAM_DRAW);
              }
              if (iCount + ic > batchIdxCap) {
                while (batchIdxCap < iCount + ic) batchIdxCap *= 2;
                const nextI = new Uint16Array(batchIdxCap);
                nextI.set(batchIndices.subarray(0, iCount));
                batchIndices = nextI;
                if (batchVao) gl.bindVertexArray(batchVao);
                gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, batchIbo);
                gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, batchIndices.byteLength, gl.STREAM_DRAW);
              }

              const cf = constFlags[d];
              const maskCtx = drawMasks ? drawMasks[d] : null;
              const useMask = maskCtx != null && maskCtx._isUsing;
              const shIdx = useMask ? ((cf & 8) !== 0 ? 2 : 1) : 0;
              const blend = (cf & 1) !== 0 ? 1 : ((cf & 2) !== 0 ? 2 : 0);
              const cull = (cf & 4) === 0 ? 1 : 0;
              const tex = textures[texIndices[d]] || null;
              const cOff = d * 4;
              const mR = mulColors ? mulColors[cOff] : 1;
              const mG = mulColors ? mulColors[cOff + 1] : 1;
              const mB = mulColors ? mulColors[cOff + 2] : 1;
              const mA = mulColors ? mulColors[cOff + 3] : 1;
              const sR = scrColors ? scrColors[cOff] : 0;
              const sG = scrColors ? scrColors[cOff + 1] : 0;
              const sB = scrColors ? scrColors[cOff + 2] : 0;
              const sA = scrColors ? scrColors[cOff + 3] : 1;

              const verts = rawDrawables.vertexPositions[d];
              const uvs = rawDrawables.vertexUvs[d];
              const idxs = rawDrawables.indices[d];
              const op = opacities[d];
              const baseVert = vCount;
              let vo = baseVert * 5;
              const vc2 = vc * 2;
              for (let k = 0; k < vc2; k += 2) {
                batchVerts[vo]     = verts[k];
                batchVerts[vo + 1] = verts[k + 1];
                batchVerts[vo + 2] = uvs[k];
                batchVerts[vo + 3] = uvs[k + 1];
                batchVerts[vo + 4] = op;
                vo += 5;
              }
              const iStart = iCount;
              for (let k = 0; k < ic; k++) {
                batchIndices[iStart + k] = idxs[k] + baseVert;
              }
              vCount += vc;
              iCount += ic;

              const prevCmd = cmdCount > 0 ? drawCmds[cmdCount - 1] : null;
              if (
                prevCmd &&
                prevCmd.shIdx === shIdx &&
                prevCmd.blend === blend &&
                prevCmd.cull === cull &&
                prevCmd.tex === tex &&
                prevCmd.maskCtx === (useMask ? maskCtx : null) &&
                prevCmd.mR === mR && prevCmd.mG === mG && prevCmd.mB === mB && prevCmd.mA === mA &&
                prevCmd.sR === sR && prevCmd.sG === sG && prevCmd.sB === sB && prevCmd.sA === sA
              ) {
                prevCmd.count += ic;
              } else {
                let cmd = drawCmds[cmdCount];
                if (!cmd) {
                  cmd = {};
                  drawCmds[cmdCount] = cmd;
                }
                cmd.start = iStart;
                cmd.count = ic;
                cmd.shIdx = shIdx;
                cmd.blend = blend;
                cmd.cull = cull;
                cmd.tex = tex;
                cmd.maskCtx = useMask ? maskCtx : null;
                cmd.mR = mR; cmd.mG = mG; cmd.mB = mB; cmd.mA = mA;
                cmd.sR = sR; cmd.sG = sG; cmd.sB = sB; cmd.sA = sA;
                cmdCount++;
              }
            }

            flushMainBatch();
          };
        }

        function installFastCubismPipeline(model) {
          disposeFastCubismPipeline();
          if (!model?.internalModel) return;
          try {
            patchFastPhysics(model.internalModel.physics, model.internalModel.coreModel);
          } catch (_) {}
          try {
            patchFastRenderer(model);
          } catch (_) {}
        }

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
          sleepy:  { tilt:  4.0, pitch:  -8.5, yaw:   0.0, smile:  0.18, mouthOpen: 0.14, mouthZ:  0.00, mouthPress:  0.00, mouthFunnel: 0.25, cheekPuff: 0.00, eyeCeiling: 0.36, eyeOffX: 0.00, eyeOffY: -0.35, browLY: -0.48, browRY: -0.48, browLA: -0.20, browRA: -0.20, eyeSmile:  0.10, blush: 0.00, shadow: 0.00, star: 0.00, tears: 0.00 }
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

        function ensureMusicNoteTextures() {
          if (musicNoteTextures) return musicNoteTextures;
          const glyphs = ["♪", "♫", "♩"];
          const palette = [0xEADFFF, 0xD4BEFF, 0xF7ECFF];
          musicNoteTextures = glyphs.map((glyph, idx) => {
            const txt = new PIXI.Text(glyph, {
              fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Rounded', sans-serif",
              fontSize: 15,
              fontWeight: "600",
              fill: palette[idx],
              dropShadow: true,
              dropShadowColor: 0x8F6DFF,
              dropShadowBlur: 6,
              dropShadowAlpha: 0.72,
              dropShadowDistance: 0
            });
            txt.updateText(false);
            const tex = app.renderer.generateTexture(txt);
            txt.destroy(true);
            return tex;
          });
          return musicNoteTextures;
        }

        function spawnMusicNote() {
          const textures = ensureMusicNoteTextures();
          const tex = textures[Math.floor(Math.random() * textures.length)];
          const sprite = new PIXI.Sprite(tex);
          sprite.anchor.set(0.5);
          const side = Math.random() < 0.62 ? 1 : -1;
          const startX = lastCrownStageX + side * (lastHeadOpeningPx * (0.56 + Math.random() * 0.24));
          const startY = lastCrownStageY + 12 + Math.random() * 34;
          sprite.x = startX;
          sprite.y = startY;
          sprite.alpha = 0;
          musicNotesLayer.addChild(sprite);
          const noteTempo = musicTempoNormSmooth;
          activeMusicNotes.push({
            sprite,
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

        function refreshCrownAnchor() {
          if (!currentModel?.internalModel) return;
          if (!crownDrawableIndices.length) {
            calibrateCrownDrawables();
          }
          const internal = currentModel.internalModel;
          if (!crownDrawableIndices.length) return;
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

        function updateMusicNotes(dt) {
          const now = performance.now();
          const maxNotes = musicTempoNormSmooth > 0.65 ? 5 : 4;
          if (musicActiveMix > 0.35 && musicGrooveLevel > 0.18 && now >= nextMusicNoteAt && activeMusicNotes.length < maxNotes) {
            if (activeAccessory !== "santaHat") {
              refreshCrownAnchor();
            }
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
              n.sprite.destroy(false);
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

          if (!currentModel || !currentModel.internalModel || activeAccessory !== "santaHat") {
            if (hatSprite) hatSprite.visible = false;
            return;
          }

          refreshCrownAnchor();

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

        window.addEventListener("resize", () => {
          layoutModel();
          if (!isStagePaused && currentModel) {
            app.renderer.render(app.stage);
          }
        });

        function cachedParamIndex(core, id) {
          let idx = paramIndexCache.get(id);
          if (idx === undefined) {
            idx = core.getParameterIndex(id);
            paramIndexCache.set(id, idx);
          }
          return idx;
        }

        function setParamSafe(core, id, value, weight = 1.0) {
          try {
            const idx = cachedParamIndex(core, id);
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
            const idx = cachedParamIndex(core, id);
            if (idx < 0) return;
            let bounds = paramBoundsCache.get(idx);
            if (bounds === undefined) {
              bounds = {
                lo: core.getParameterMinimumValue(idx),
                hi: core.getParameterMaximumValue(idx),
                def: core.getParameterDefaultValue(idx)
              };
              paramBoundsCache.set(idx, bounds);
            }
            const n = clamp(signedNorm, -1.0, 1.0);
            const val = n >= 0 ? bounds.def + (bounds.hi - bounds.def) * n : bounds.def + (bounds.def - bounds.lo) * n;
            core.setParameterValueByIndex(idx, clamp(val, bounds.lo, bounds.hi));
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
              const sx = cw / 4096;
              const sy = ch / 4096;
              // Always use a fresh canvas + uncached BaseTexture so PixiJS TextureCache NEVER aliases
              // the new texture to `prevSwapped` (destroying an aliased BaseTexture corrupts WebGL texture bindings).
              const canvas = document.createElement("canvas");
              canvas.width = cw;
              canvas.height = ch;
              const ctx = canvas.getContext("2d");
              ctx.clearRect(0, 0, cw, ch);
              ctx.drawImage(origSource, 0, 0, cw, ch);
              for (const p of list) {
                const px = p.x * sx;
                const py = p.y * sy;
                const pw = p.w * sx;
                const ph = p.h * sy;
                ctx.save();
                ctx.globalCompositeOperation = "destination-out";
                ctx.drawImage(p.img, px, py, pw, ph);
                ctx.globalCompositeOperation = "source-over";
                ctx.drawImage(p.img, px, py, pw, ph);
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
            disposeFastCubismPipeline();
            disposeSwappedOutfitTextures();
            originalModelTextures = [];
            if (currentModel) {
              app.stage.removeChild(currentModel);
              currentModel.destroy({ children: true, texture: true, baseTexture: true });
              currentModel = null;
              PIXI.utils.clearTextureCache();
            }
            const res = await fetch(modelUrl);
            if (!res.ok) throw new Error("Model settings HTTP " + res.status);
            const modelJson = await res.json();
            availableExpressions = (modelJson?.FileReferences?.Expressions || [])
              .map(entry => entry?.Name)
              .filter(Boolean);

            const model = await PIXI.live2d.Live2DModel.from(modelUrl, {
              autoInteract: false,
              autoUpdate: false
            });
            currentModel = model;
            paramIndexCache = new Map();
            paramBoundsCache = new Map();
            originalModelTextures = Array.isArray(model.textures) ? model.textures.slice() : [];
            lastFrameTime = performance.now();
            lastPumpAt = lastFrameTime;
            bumpActivity(2500);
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
            installFastCubismPipeline(model);
            model.update(16);
            calibrateCrownDrawables();
            app.renderer.render(app.stage);
            scheduleNextPump(ACTIVE_INTERVAL_MS);
            post("ready", { expressions: availableExpressions });
          } catch (err) {
            post("error", { message: String(err && err.message ? err.message : err) });
          }
        }

        window.vesperPet = {
          loadModel,
          setPaused(paused) {
            const next = !!paused;
            if (next === isStagePaused) return;
            isStagePaused = next;
            if (isStagePaused) {
              if (pumpTimerId !== null) {
                clearTimeout(pumpTimerId);
                pumpTimerId = null;
              }
            } else {
              lastFrameTime = performance.now();
              lastPumpAt = lastFrameTime;
              bumpActivity(1200);
              scheduleNextPump(0);
            }
          },
          setGaze(nx, ny) {
            gazeTargetX = Math.max(-1, Math.min(1, nx));
            gazeTargetY = Math.max(-1, Math.min(1, ny));
            bumpActivity(1400);
          },
          setIdleSeconds(sec) {
            idleSeconds = Math.max(0, Number(sec) || 0);
          },
          nudge(kind = "attentive") {
            nudgeType = String(kind || "attentive");
            nudgeProgress = 0.0;
            bumpActivity(1200);
          },
          setMood(mood, durationMs = 5200) {
            if (moodResetTimer) {
              clearTimeout(moodResetTimer);
              moodResetTimer = null;
            }
            const key = moodPresets[mood] ? mood : "gentle";
            activeMood = key;
            isMoodLocked = (key !== "gentle" && durationMs === 0);
            bumpActivity(1600);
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
              bumpActivity(2000);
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
            bumpActivity(2000);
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
