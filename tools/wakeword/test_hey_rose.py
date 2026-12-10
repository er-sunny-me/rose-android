import argparse
import math
import os
import queue
import sys
import time
import wave
import numpy as np
import sounddevice as sd
from scipy.signal import resample_poly
from openwakeword.model import Model

try:
    import winsound
except ImportError:
    winsound = None

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL_PATH = os.path.join(HERE, "hey_rose.onnx")
TARGET_SR = 16000
CHUNK_SAMPLES_16K = 1280  # 80ms frame expected by openWakeWord


def load_model(vad_threshold: float = 0.0) -> Model:
    if not os.path.exists(MODEL_PATH):
        raise FileNotFoundError(f"Missing model file: {MODEL_PATH}")
    return Model(
        wakeword_models=[MODEL_PATH],
        inference_framework="onnx",
        vad_threshold=vad_threshold,
    )


def list_input_devices() -> None:
    hostapis = sd.query_hostapis()
    print("Available Input Devices:")
    for idx, dev in enumerate(sd.query_devices()):
        if dev["max_input_channels"] > 0:
            hname = hostapis[dev["hostapi"]]["name"]
            print(
                f"  [{idx:2d}] {dev['name']} ({hname}, ch={dev['max_input_channels']}, sr={int(dev['default_samplerate'])})"
            )


def pick_input_candidates(explicit_device: int | None) -> list[int]:
    if explicit_device is not None:
        return [explicit_device]

    hostapis = sd.query_hostapis()
    devs = list(sd.query_devices())
    # Prefer Windows WASAPI -> Windows DirectSound -> MME (never brittle MME Bluetooth first)
    api_rank = {"Windows WASAPI": 0, "Windows DirectSound": 1, "MME": 2}
    candidates = []
    for idx, dev in enumerate(devs):
        if dev["max_input_channels"] <= 0:
            continue
        hname = hostapis[dev["hostapi"]]["name"]
        if hname not in api_rank:
            continue
        name_l = dev["name"].lower()
        # Prefer stable built-in mic first, then earbuds/virtual mics
        dev_rank = 1
        if "realtek" in name_l and "stereo mix" not in name_l:
            dev_rank = 0
        elif "noise earbuds" in name_l or "headset" in name_l:
            dev_rank = 2
        elif "nvidia" in name_l:
            dev_rank = 3
        elif "mapper" in name_l or "primary" in name_l:
            dev_rank = 4
        candidates.append((api_rank[hname], dev_rank, idx))

    candidates.sort()
    return [idx for _, _, idx in candidates]


def resample_to_16k(mono_float: np.ndarray, src_sr: int) -> np.ndarray:
    if src_sr == TARGET_SR:
        return mono_float
    g = math.gcd(TARGET_SR, src_sr)
    up = TARGET_SR // g
    down = src_sr // g
    return resample_poly(mono_float, up, down)


def run_benchmark(threshold: float = 0.5) -> None:
    print("Loading hey_rose.onnx pipeline (melspectrogram + embedding + hey_rose)...")
    t0 = time.perf_counter()
    model = load_model()
    load_ms = (time.perf_counter() - t0) * 1000.0
    model_key = list(model.models.keys())[0]
    print(f"Loaded '{model_key}' in {load_ms:.1f} ms")

    def eval_frames(label: str, pcm_int16: np.ndarray):
        model.reset()
        scores = []
        latencies = []
        for i in range(0, len(pcm_int16) - CHUNK_SAMPLES_16K + 1, CHUNK_SAMPLES_16K):
            chunk = pcm_int16[i : i + CHUNK_SAMPLES_16K]
            ts = time.perf_counter()
            pred = model.predict(chunk)
            latencies.append((time.perf_counter() - ts) * 1000.0)
            scores.append(float(pred.get(model_key, 0.0)))
        arr = np.array(scores, dtype=np.float32)
        avg_ms = float(np.mean(latencies)) if latencies else 0.0
        max_sc = float(np.max(arr)) if len(arr) else 0.0
        mean_sc = float(np.mean(arr)) if len(arr) else 0.0
        fp = int(np.sum(arr >= threshold))
        print(
            f"  {label:22s} | frames={len(arr):3d} | avg_lat={avg_ms:5.2f} ms | "
            f"mean_score={mean_sc:.4f} | max_score={max_sc:.4f} | triggers(>={threshold})={fp}"
        )

    rng = np.random.RandomState(42)
    silence = np.zeros(TARGET_SR * 5, dtype=np.int16)
    low_room = rng.normal(0, 120, TARGET_SR * 5).clip(-32768, 32767).astype(np.int16)
    loud_noise = rng.normal(0, 4000, TARGET_SR * 5).clip(-32768, 32767).astype(np.int16)
    speech_like_tone = (
        (np.sin(2 * np.pi * 220 * np.arange(TARGET_SR * 5) / TARGET_SR) * 3500)
        + rng.normal(0, 400, TARGET_SR * 5)
    ).clip(-32768, 32767).astype(np.int16)

    print("\nRunning synthetic false-trigger & latency check (5s each):")
    eval_frames("Silence (5s)", silence)
    eval_frames("Quiet room noise (5s)", low_room)
    eval_frames("Loud noise (5s)", loud_noise)
    eval_frames("Speech-band tone (5s)", speech_like_tone)
    print("\nSynthetic sanity check complete. Run without --benchmark for live mic test!")


def run_wav(wav_path: str, threshold: float = 0.5) -> None:
    model = load_model()
    model_key = list(model.models.keys())[0]
    with wave.open(wav_path, "rb") as wf:
        sr = wf.getframerate()
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        raw = wf.readframes(wf.getnframes())
    if sw != 2:
        raise ValueError(f"Expected 16-bit PCM WAV, got sample_width={sw}")
    pcm = np.frombuffer(raw, dtype=np.int16).astype(np.float32)
    if ch > 1:
        pcm = pcm.reshape(-1, ch).mean(axis=1)
    if sr != TARGET_SR:
        pcm = resample_to_16k(pcm, sr)
    pcm16 = np.clip(pcm, -32768, 32767).astype(np.int16)

    hits = []
    max_score = 0.0
    for i in range(0, len(pcm16) - CHUNK_SAMPLES_16K + 1, CHUNK_SAMPLES_16K):
        chunk = pcm16[i : i + CHUNK_SAMPLES_16K]
        score = float(model.predict(chunk).get(model_key, 0.0))
        if score > max_score:
            max_score = score
        if score >= threshold:
            sec = i / TARGET_SR
            hits.append((sec, score))
            print(f"  [HIT @ {sec:6.2f}s] {model_key} score={score:.4f}")
    print(f"Summary for '{wav_path}': max_score={max_score:.4f}, hits(>={threshold})={len(hits)}")


def run_live_mic(
    threshold: float = 0.35,
    cooldown_sec: float = 1.5,
    vad: float = 0.0,
    explicit_device: int | None = None,
) -> None:
    model = load_model(vad_threshold=vad)
    model_key = list(model.models.keys())[0]
    hostapis = sd.query_hostapis()
    candidates = pick_input_candidates(explicit_device)
    if not candidates:
        raise RuntimeError("No input microphone devices found.")

    dev_idx = candidates[0]
    dev_info = sd.query_devices(dev_idx)
    hname = hostapis[dev_info["hostapi"]]["name"]
    src_sr = int(dev_info["default_samplerate"]) or 48000
    ch = min(2, int(dev_info["max_input_channels"]))
    block_in = max(256, int(round(src_sr * 0.08)))

    print("=" * 68)
    print(f"  Hey Rose Wake Word Live Tester  (model={model_key})")
    print(f"  Mic [{dev_idx}]: {dev_info['name']} [{hname}, {src_sr}Hz -> 16kHz, {ch}ch]")
    print(f"  Threshold: {threshold:.2f}  |  (Use --list / --device ID to switch mic)")
    print("  Boliye: 'Hey Rose' ... (Ctrl+C to stop)")
    print("=" * 68)

    audio_q: queue.Queue[np.ndarray] = queue.Queue(maxsize=40)
    buf_16k = np.zeros(0, dtype=np.int16)
    hits = 0
    max_score = 0.0
    last_hit_at = 0.0
    last_print_at = 0.0

    def callback(indata, frames, time_info, status):
        try:
            audio_q.put_nowait(indata.copy())
        except queue.Full:
            pass

    while True:
        try:
            with sd.InputStream(
                device=dev_idx,
                samplerate=src_sr,
                channels=ch,
                dtype="int16",
                blocksize=block_in,
                callback=callback,
            ):
                while True:
                    block = audio_q.get()
                    mono = block.mean(axis=1).astype(np.float32) if block.shape[1] > 1 else block[:, 0].astype(np.float32)
                    pcm_f = resample_to_16k(mono, src_sr)
                    pcm16 = np.clip(pcm_f, -32768, 32767).astype(np.int16)
                    buf_16k = np.concatenate([buf_16k, pcm16])

                    while len(buf_16k) >= CHUNK_SAMPLES_16K:
                        chunk = buf_16k[:CHUNK_SAMPLES_16K]
                        buf_16k = buf_16k[CHUNK_SAMPLES_16K:]
                        rms = int(np.sqrt(np.mean(chunk.astype(np.float32) ** 2)))
                        pred = model.predict(chunk)
                        score = float(pred.get(model_key, 0.0))
                        if score > max_score:
                            max_score = score

                        now = time.time()
                        if score >= threshold and (now - last_hit_at) >= cooldown_sec:
                            hits += 1
                            last_hit_at = now
                            ts = time.strftime("%H:%M:%S")
                            print(
                                f"\n[{ts}] >>> DETECTED 'Hey Rose'! score={score:.4f} (hits={hits}, rms={rms}) <<<",
                                flush=True,
                            )
                            if winsound is not None:
                                try:
                                    winsound.Beep(1200, 140)
                                except Exception:
                                    pass
                        elif score >= max(0.18, threshold * 0.55) and (now - last_hit_at) >= 0.8 and (now - last_print_at) >= 0.25:
                            last_print_at = now
                            print(f"\n  [near miss] score={score:.3f} (rms={rms}, threshold={threshold:.2f})", flush=True)
                        elif (now - last_print_at) >= 0.16:
                            last_print_at = now
                            bars = int(min(20, max(0, round(score * 20))))
                            meter = "#" * bars + "-" * (20 - bars)
                            sys.stdout.write(
                                f"\rMicRMS:{rms:5d} | Score:[{meter}] {score:.3f} | Peak:{max_score:.3f} | Hits:{hits}  "
                            )
                            sys.stdout.flush()
        except KeyboardInterrupt:
            print(f"\n\nStopped. Total detections: {hits}, Peak score seen: {max_score:.4f}")
            return
        except sd.PortAudioError as e:
            print(f"\n[Audio stream warning: {e}] Switching/reopening mic in 1s...", flush=True)
            time.sleep(1.0)
            if explicit_device is None and len(candidates) > 1:
                candidates.append(candidates.pop(0))
                dev_idx = candidates[0]
                dev_info = sd.query_devices(dev_idx)
                hname = hostapis[dev_info["hostapi"]]["name"]
                src_sr = int(dev_info["default_samplerate"]) or 48000
                ch = min(2, int(dev_info["max_input_channels"]))
                block_in = max(256, int(round(src_sr * 0.08)))
                print(f"Switched to Mic [{dev_idx}]: {dev_info['name']} [{hname}]", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Test hey_rose.onnx wake word accuracy & latency")
    parser.add_argument("--threshold", type=float, default=0.35, help="Detection score threshold (default 0.35)")
    parser.add_argument("--vad", type=float, default=0.0, help="Optional Silero VAD threshold (0.0 disables, e.g. 0.4)")
    parser.add_argument("--device", type=int, default=None, help="Specific PortAudio input device ID")
    parser.add_argument("--list", action="store_true", help="List available microphones and exit")
    parser.add_argument("--benchmark", action="store_true", help="Run offline synthetic benchmark & latency check")
    parser.add_argument("--wav", type=str, default="", help="Test a WAV recording file")
    args = parser.parse_args()

    if args.list:
        list_input_devices()
    elif args.benchmark:
        run_benchmark(threshold=args.threshold)
    elif args.wav:
        run_wav(args.wav, threshold=args.threshold)
    else:
        run_live_mic(threshold=args.threshold, vad=args.vad, explicit_device=args.device)


if __name__ == "__main__":
    main()
