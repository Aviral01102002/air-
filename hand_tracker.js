(() => {
  const version = '0.10.21';
  const cdn = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@' + version;
  const model = 'https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task';
  let landmarker;
  function load() {
    landmarker ??= import(cdn + '/vision_bundle.mjs').then(async (vision) => {
      const files = await vision.FilesetResolver.forVisionTasks(cdn + '/wasm');
      return vision.HandLandmarker.createFromOptions(files, {
        baseOptions: {modelAssetPath: model},
        runningMode: 'VIDEO',
        numHands: 1,
      });
    }).catch((error) => {
      landmarker = undefined;
      throw error;
    });
    return landmarker;
  }

  let generation = 0;
  let stream;
  let video;
  let frame;
  let lastTime = -1;
  let rawDrawCounter = 0;
  let debouncedDraw = false;
  let recognition;

  function startSpeech(onVoice) {
    const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!SpeechRecognition) return;
    try {
      recognition = new SpeechRecognition();
      recognition.continuous = true;
      recognition.interimResults = false;
      recognition.lang = 'hi-IN';
      recognition.onresult = (event) => {
        const last = event.results.length - 1;
        const text = event.results[last][0].transcript.trim().toLowerCase();
        if (onVoice && text) {
          try {
            onVoice(text.toJS);
          } catch (e) {
            onVoice(text);
          }
        }
      };
      recognition.onerror = () => {};
      recognition.onend = () => {
        if (stream && recognition) {
          try { recognition.start(); } catch (e) {}
        }
      };
      recognition.start();
    } catch (e) {}
  }

  function stop() {
    generation++;
    cancelAnimationFrame(frame);
    stream?.getTracks().forEach((track) => track.stop());
    stream = undefined;
    if (video) video.srcObject = null;
    if (recognition) {
      try { recognition.stop(); } catch (e) {}
      recognition = null;
    }
    rawDrawCounter = 0;
    debouncedDraw = false;
  }

  window.airSketchStop = stop;
  window.addEventListener('pagehide', stop);
  window.airSketchStart = async (element, onFrame, onStatus, onVoice) => {
    stop();
    const session = generation;
    video = element;
    rawDrawCounter = 0;
    debouncedDraw = false;

    try {
      if (!navigator.mediaDevices?.getUserMedia) {
        throw new Error('Open the app on HTTPS or localhost for camera access.');
      }
      const camera = await navigator.mediaDevices.getUserMedia({
        video: {facingMode: 'user', width: {ideal: 640}, height: {ideal: 480}},
        audio: true,
      });
      if (session !== generation) {
        camera.getTracks().forEach((track) => track.stop());
        return;
      }
      stream = camera;
      video.srcObject = stream;
      stream.getVideoTracks()[0].addEventListener('ended', () => {
        if (session !== generation) return;
        stop();
        onStatus(false, 'Camera disconnected.');
      });
      await video.play();

      if (onVoice) {
        startSpeech(onVoice);
      }

      const tracker = await load();
      if (session !== generation) return;
      onStatus(true, 'Camera & Voice active! Draw with finger or speak ("red", "gola banao", "mitao", "saaf").');
      lastTime = -1;
      let lastInference = -Infinity;
      const tick = (now) => {
        if (session !== generation) return;
        try {
          if (now - lastInference >= 32 && video.readyState >= 2 && video.currentTime !== lastTime) {
            lastInference = now;
            lastTime = video.currentTime;
            const points = tracker.detectForVideo(video, now).landmarks[0];
            if (points) {
              const aspect = video.videoWidth / video.videoHeight;
              const distance = (a, b) => Math.hypot(
                (points[a].x - points[b].x) * aspect,
                points[a].y - points[b].y,
              );

              // Finger extension check: distance(wrist 0, tip) > distance(wrist 0, PIP joint) * 1.1
              const isUp = (tip, pip) => distance(0, tip) > distance(0, pip) * 1.1;
              const indexUp = isUp(8, 6);
              const middleUp = isUp(12, 10);
              const ringUp = isUp(16, 14);
              const pinkyUp = isUp(20, 18);

              // ONLY index finger raised (middle, ring, pinky folded) = DRAW
              const onlyIndexUp = indexUp && !middleUp && !ringUp && !pinkyUp;

              // Thumb-index pinch alternative
              const pinchRatio = distance(4, 8) / Math.max(distance(0, 9), 0.001);
              const isPinched = pinchRatio < 0.28;

              const rawDraw = onlyIndexUp || isPinched;

              // 3-frame debounce so the pen doesn't flicker on/off
              if (rawDraw) {
                rawDrawCounter = Math.min(3, rawDrawCounter + 1);
                if (rawDrawCounter >= 3) {
                  debouncedDraw = true;
                }
              } else {
                rawDrawCounter = Math.max(0, rawDrawCounter - 1);
                if (rawDrawCounter <= 0) {
                  debouncedDraw = false;
                }
              }

              const sentRatio = debouncedDraw ? 0.0 : Math.max(pinchRatio, 0.5);
              onFrame(true, 1 - points[8].x, points[8].y, sentRatio);
            } else {
              rawDrawCounter = 0;
              debouncedDraw = false;
              onFrame(false, 0, 0, 0);
            }
          }
          frame = requestAnimationFrame(tick);
        } catch (error) {
          stop();
          onStatus(false, 'Hand tracking stopped. Try enabling the camera again.');
        }
      };
      frame = requestAnimationFrame(tick);
    } catch (error) {
      if (session !== generation) return;
      stop();
      const messages = {
        NotAllowedError: 'Allow camera & microphone access in your browser and try again.',
        NotFoundError: 'No camera or microphone was found.',
        NotReadableError: 'The camera/mic is unavailable. Check whether another app is using it.',
      };
      onStatus(false, messages[error.name] || error.message || 'Could not start camera or voice tracking.');
    }
  };
})();
