"""Build short, labeled timing controls from the same offline gallery photographs."""
import subprocess


def make_video_samples(out, ffmpeg, frames):
    coffee, portrait, rocket = frames
    face = portrait.resize((256, 256))

    def encode(path, pictures, fps, options=(), audio=False):
        args = [ffmpeg, "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                "-s", "256x256", "-r", str(fps), "-i", "pipe:0"]
        if audio:
            args += ["-f", "lavfi", "-i", "sine=frequency=440:duration=0.4"]
        if path.suffix == ".webm":
            args += ["-c:v", "libvpx-vp9", "-c:a", "libopus"]
        else:
            args += ["-c:v", "libx264", "-c:a", "aac"]
        args += ["-pix_fmt", "yuv420p", *options, str(path)]
        subprocess.run(args, input=b"".join(im.tobytes() for im in pictures), check=True)

    def labeled(name, filename, pictures, labels, fps, note, **kwargs):
        encode(out / filename, pictures, fps, **kwargs)
        return dict(name=name, file=filename, people=True, skin=True, note=note,
                    expectedFrames=["Masked" if positive else "Clear" for positive in labels])

    labels = [6 <= i < 12 or i in (17, 20) for i in range(24)]
    pictures = [coffee if i < 6 else rocket for i in range(24)]
    for i, positive in enumerate(labels):
        if positive:
            pictures[i] = face.copy()
            if 6 <= i < 12:
                pictures[i].paste(face, ((i - 6) * 3, 0))
    motion = labeled("60 fps · cuts and motion", "motion-60.mp4", pictures, labels, 60,
                     "A moving portrait, a cut and two one-frame appearances. Compare full rate and fast.", audio=True)
    burst = labeled("120 fps · between-frame appearance", "burst-120.webm",
                    [face if i == 1 else rocket for i in range(24)], [i == 1 for i in range(24)], 120,
                    "One portrait between 30 fps ticks. The fast export should contain only the launch pad.", audio=True)

    # A slow timeline with a 120 fps burst at 0.2 s. Frame 2 covers the 0.2 s tick.
    pts = [0, 24, 25, 26, 27, 48, 72]
    expr = str(pts[-1])
    for i in reversed(range(len(pts) - 1)):
        expr = f"if(eq(N,{i}),{pts[i]},{expr})"
    variable = labeled("Variable frame rate", "variable-rate.mp4",
                       [coffee, face, rocket, face, rocket, face, coffee], [0, 1, 0, 1, 0, 1, 0], 120,
                       "Slow sections surround a short 120 fps burst.",
                       options=["-bf", "0", "-vf", f"settb=1/120,setpts='{expr}'", "-fps_mode:v", "vfr", "-enc_time_base:v", "1:120",
                                "-bsf:v", "setts=duration=1"])
    qa = out / "timing"
    qa.mkdir(exist_ok=True)
    for rate, stem in [(24, "24"), (30, "30"), ("30000/1001", "2997")]:
        encode(qa / f"clear-{stem}.mp4", [rocket] * 6, rate)
    return [motion, burst, variable]
