"""Build short, labeled timing controls from the same offline gallery photographs."""
import subprocess


def make_video_samples(out, ffmpeg, frames, flower):
    coffee, portrait, rocket = frames
    face = portrait.resize((256, 256))

    def encode(path, pictures, fps, options=(), audio=False, video_codec=None):
        args = [ffmpeg, "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                "-s", "256x256", "-r", str(fps), "-i", "pipe:0"]
        if audio:
            args += ["-f", "lavfi", "-i", "sine=frequency=440:duration=0.4"]
        if path.suffix == ".webm":
            args += ["-c:v", video_codec or "libvpx-vp9", "-c:a", "libopus"]
        else:
            args += ["-c:v", video_codec or "libx264", "-c:a", "aac"]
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
    encode(qa / "clear-audio.webm", [rocket] * 4, 8, audio=True)
    # Clear originals keep their input format. Exercise the animation player on
    # each codec, finite repeats and an infinite loop at unequal frame delays.
    for extension, format_name, loops in [("gif", "GIF", 1), ("webp", "WEBP", 0), ("apng", "PNG", 2)]:
        rocket.save(qa / ("clear-animation." + extension), format=format_name, save_all=True,
                    append_images=[coffee], duration=[140, 260], loop=loops,
                    **({"lossless": True} if extension == "webp" else {}))
    # Use the same 1-second timeline to compare web delivery containers. Keep
    # the fragmented MP4 initialization and media boxes together for offline use.
    web_frames = [rocket, face, face, coffee]
    web_labels = [False, True, True, False]
    web = [
        labeled("Web MP4 · fast start", "web-progressive.mp4", web_frames, web_labels, 4,
                "A progressive H.264 download with the movie index before the video data.",
                options=["-movflags", "+faststart"]),
        labeled("Web player · fragmented MP4", "web-fragmented.mp4", web_frames, web_labels, 4,
                "One initialization and two H.264 media fragments, as used in adaptive web players.",
                options=["-g", "2", "-keyint_min", "2", "-sc_threshold", "0", "-bf", "0",
                         "-movflags", "+empty_moov+default_base_moof+frag_keyframe"]),
        labeled("HLS · transport-stream segment", "web-segment.ts", web_frames, web_labels, 4,
                "A local H.264 MPEG-TS segment with its own keyframe and stream headers.",
                options=["-g", "4", "-bf", "0", "-muxdelay", "0", "-muxpreload", "0"]),
        labeled("WebM · muted VP8", "web-vp8.webm", web_frames, web_labels, 4,
                "A silent VP8 WebM, like an inline autoplay clip.", video_codec="libvpx",
                options=["-crf", "8", "-b:v", "2M"]),
        labeled("WebM · AV1", "web-av1.webm", web_frames, web_labels, 4,
                "An AV1 web clip decoded by the bundled offline helper.", video_codec="libaom-av1",
                options=["-cpu-used", "8", "-crf", "23", "-b:v", "0"]),
    ]
    # Retain camera motion and audio in a real, short, all-clear web video.
    name = "web-flower.mp4"
    subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-ss", "2.66", "-i", str(flower), "-t", "1",
                    "-map", "0:v:0", "-map", "0:a:0", "-vf", "fps=6,scale=480:270",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-movflags",
                    "+faststart", "-map_metadata", "-1", str(out / name)], check=True)
    web.append(dict(name="Filmed web video · flowers", file=name, people=False, skin=False,
                    note="Real outdoor motion and audio from the MDN flower sample. Every frame should stay clear.",
                    expectedFrames=["Clear"] * 6))
    return [motion, burst, variable, *web]
