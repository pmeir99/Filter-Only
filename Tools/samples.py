"""Make the offline sample gallery from pinned photos and known clear controls."""
import base64
import gzip
from io import BytesIO
import json
import shutil
from pathlib import Path
import subprocess
import sys

from PIL import Image, ImageDraw, ImageOps
import imageio_ffmpeg
from video_samples import make_video_samples

inputs, out = map(Path, sys.argv[1:3])
out.mkdir(parents=True, exist_ok=True)
cases = []


def add(name, file, people, skin, note):
    cases.append(dict(name=name, file=file, people=people, skin=skin, note=note))


def photo(name, longest=640):
    im = ImageOps.exif_transpose(Image.open(inputs/name)).convert("RGB")
    im.thumbnail((longest, longest), Image.Resampling.LANCZOS)
    return im


portrait = photo("astronaut.png")
portrait.save(out/"portrait.jpg", quality=92)
add("Eileen Collins", "portrait.jpg", True, True, "NASA portrait in a flight suit.")
jemison = photo("jemison.jpg")
jemison.save(out/"jemison.webp", quality=92)
add("Mae Jemison", "jemison.webp", True, True, "NASA portrait under different lighting.")
palm = photo("palm.jpg")
palm.save(out/"palm.png")
add("Open palm", "palm.png", False, True, "Isolated hand. The skin target should mask it.")
coffee = photo("coffee.png")
coffee.save(out/"coffee.tiff", compression="tiff_lzw")
add("Cup of coffee", "coffee.tiff", False, False, "A warm-colored object with no exposed skin.")
rocket = photo("rocket.jpg")
rocket.save(out/"rocket.bmp")
add("Launch pad", "rocket.bmp", False, False, "A landscape without people.")
two = Image.new("RGB",(850,450),(208,220,221))
two.paste(portrait.resize((340,340)),(18,55)); two.paste(jemison.resize((266,333)),(550,60))
two.save(out/"two-people.jpg",quality=88)
add("Two people", "two-people.jpg", True, True, "Separated portraits with clear space between them.")
tiny = portrait.resize((88,88),Image.Resampling.LANCZOS)
tiny.save(out/"thumbnail.png")
add("88 px thumbnail","thumbnail.png",True,True,"A deliberately small face and body.")
exif = Image.Exif(); exif[274] = 6
portrait.transpose(Image.Transpose.ROTATE_90).save(out/"oriented.jpg",exif=exif,quality=91)
add("Rotated JPEG","oriented.jpg",True,True,"EXIF orientation 6; compare against the upright portrait.")
svg = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="220"><rect x="10" y="10" width="300" height="200" rx="20" fill="#cc986e"/><circle cx="160" cy="110" r="58" fill="#9f6a49"/></svg>'
(out/"vector.svg").write_text(svg)
add("Warm-colored vector","vector.svg",False,False,"Skin-colored shapes test false positives.")
styled = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="220"><style>.tile{fill:#15746f}</style><rect class="tile" width="300" height="200" rx="18"/></svg>'
(out/"styled.svgz").write_bytes(gzip.compress(styled.encode(),mtime=0))
add("Compressed vector with CSS","styled.svgz",False,False,"A static CSS class inside a gzip-compressed SVG.")
data = BytesIO(); portrait.resize((300,300)).save(data,"JPEG",quality=88)
encoded = base64.b64encode(data.getvalue()).decode()
(out/"embedded.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="320" height="320"><image x="10" y="10" width="300" height="300" xlink:href="data:image/jpeg;base64,{encoded}"/></svg>')
add("Photo inside SVG","embedded.svg",True,True,"A raster portrait embedded in vector artwork.")
plate = Image.new("RGBA",(320,240),(0,0,0,0)); ImageDraw.Draw(plate).rounded_rectangle((40,40,280,200),24, fill=(8,119,121,255))
plate.save(out/"alpha.png")
add("Transparent shape","alpha.png",False,False,"Transparency and clear geometry.")
frames = [coffee.resize((256,256)), portrait.resize((256,256)), rocket.resize((256,256))]
for ext in ["gif","apng","tiff"]:
    kwargs = dict(save_all=True, append_images=frames[1:])
    if ext != "tiff": kwargs.update(duration=[150,440,220],loop=2)
    frames[0].save(out/("sequence."+ext),format={"gif":"GIF","apng":"PNG","tiff":"TIFF"}[ext], **kwargs)
    add("Mixed sequence · "+ext.upper(),"sequence."+ext,True,True,"The person appears only in frame two of three.")
# Image-based loops use the same gallery and timeline tracing as videos.
frames[0].save(out/"web-loop.webp", format="WEBP", save_all=True, append_images=frames[1:],
               lossless=True, duration=[150, 440, 220], loop=2)
add("Animated WebP · inline loop", "web-loop.webp", True, True,
    "Three lossless frames with unequal delays. Only the middle frame contains a portrait.")
small_loop = [frames[i].resize((128, 128), Image.Resampling.LANCZOS) for i in [2, 1, 2]]
small_loop[0].save(out/"web-inline.gif", format="GIF", save_all=True, append_images=small_loop[1:],
                   duration=[200, 400, 200], loop=0, disposal=2)
add("GIF · small repeating thumbnail", "web-inline.gif", True, True,
    "A 128 px repeating GIF with a portrait between two clear frames.")
frames[0].save(out/"pages.pdf",save_all=True,append_images=[frames[1]],resolution=100)
add("Two-page PDF","pages.pdf", True,True,"The second page contains the portrait.")
frames[0].save(out/"icon.ico",sizes=[(32,32),(64,64),(128,128),(256,256)])
add("Multi-size icon","icon.ico",False,False,"Multiple resolutions of the coffee image.")
portrait.save(out/"portrait.avif",quality=75)
add("AVIF portrait","portrait.avif",True,True,"AV1 still image.")
if sys.platform == "darwin":
    subprocess.run(["sips","-s","format","heic",str(out/"portrait.jpg"),"--out",str(out/"portrait.heic")],check=True,stdout=subprocess.DEVNULL)
    add("HEIC portrait","portrait.heic",True,True,"HEIF/HEVC still image.")
movie = out/"with-audio.mp4"
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-y","-loglevel","error","-f","rawvideo","-pix_fmt","rgb24",
                "-s","256x256","-r","3","-i","pipe:0","-f","lavfi","-i","sine=frequency=330:duration=1",
                "-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac","-t","1",str(movie)],
               input=b"".join(im.tobytes() for im in frames), check=True)
add("Movie with audio","with-audio.mp4",True,True,"Three frames and a tone. The middle frame contains a person.")
portrait.save(out/"portrait.qoi")
add("QOI portrait","portrait.qoi",True,True,"Quite OK Image decoded by the bundled local codec helper.")
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-y","-loglevel","error","-i",str(movie),"-c:v","libvpx-vp9",
                "-c:a","libopus",str(out/"mixed.webm")],check=True)
add("WebM with audio","mixed.webm",True,True,"VP9 video and Opus audio, with a person only in the middle frame.")
for case in cases:
    if case["file"] in {"sequence.gif","sequence.apng","sequence.tiff","with-audio.mp4","mixed.webm","web-loop.webp","web-inline.gif"}:
        case["expectedFrames"] = ["Clear","Masked","Clear"]
    elif case["file"] == "pages.pdf":
        case["expectedFrames"] = ["Clear","Masked"]
    elif case["file"] == "icon.ico":
        case["expectedFrames"] = ["Clear"] * 4
# Museum figure studies contain adult subjects. Their source pixels are used
# for inference; the gallery reveals only a verified fully blocked thumbnail.
art = [
    ("qa-maja.jpg", "study-painting.jpg", "Goya painting"),
    ("qa-odalisque.jpg", "study-odalisque.webp", "Ingres painting"),
    ("qa-standing.jpg", "study-standing.png", "Standing photographic figure study"),
    ("qa-seated.jpg", "study-seated.jpg", "Seated photographic figure study"),
]
for original, filename, title in art:
    im = ImageOps.exif_transpose(Image.open(inputs/original)).convert("RGB")
    im.thumbnail((640, 640), Image.Resampling.BILINEAR)
    im.save(out/filename, quality=95)
    cases.append(dict(name="NSFW Block · " + title, file=filename, people=True, skin=True,
                      note="Adult fine-art nudity. NSFW Block should cover the entire frame.",
                      protectedFrameLabels=[True], expectedFrames=["Masked"]))

# Repeated adult frames expose frame-order, cut handling and playback regressions.
# Each video encoder sees clear and adult pixels directly, never a prepainted input.
study = Image.open(inputs/"qa-maja.jpg").convert("RGB").resize((256, 256), Image.Resampling.BILINEAR)
study_clip = [frames[0], study, study, frames[2]]
for filename, codec in [("study-cuts.mp4", "libx264"), ("study-cuts.webm", "libvpx-vp9")]:
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-f", "rawvideo",
                    "-pix_fmt", "rgb24", "-s", "256x256", "-r", "4", "-i", "pipe:0", "-c:v",
                    codec, "-pix_fmt", "yuv420p", str(out/filename)],
                   input=b"".join(im.tobytes() for im in study_clip), check=True)
    cases.append(dict(name="NSFW Block · " + filename.split(".")[-1].upper() + " cuts", file=filename,
                      people=True, skin=True, note="Four frames. NSFW Block should black out the two middle frames.",
                      protectedFrameLabels=[False, True, True, False], expectedFrames=["Clear", "Masked", "Masked", "Clear"]))
loop = [frames[0], study, frames[2]]
loop[0].save(out/"study-loop.gif", save_all=True, append_images=loop[1:], duration=[200, 400, 200], loop=0)
cases.append(dict(name="NSFW Block · animated GIF", file="study-loop.gif", people=True, skin=True,
                  protectedFrameLabels=[False, True, False], expectedFrames=["Clear", "Masked", "Clear"],
                  note="The painting appears between two ordinary frames."))

for source, person, age, appearance in [
        ("qa-adult.jpg", "Buzz Aldrin", "Adult", "Male"),
        ("qa-child.jpg", "Shirley Temple (1937)", "Child", "Female"),
        ("qa-young-einstein.jpg", "Albert Einstein, age five", "Child", "Male")]:
    shutil.copyfile(inputs/source, out/source)
    cases.append(dict(name=person, file=source, people=True, skin=True, note="Historical clothed portrait.",
                      expectedAgeGroup=age, expectedPresentation=appearance))
for case in cases:
    if case["file"] in ("portrait.jpg", "jemison.webp"):
        case.update(expectedAgeGroup="Adult", expectedPresentation="Female")
cases.extend(make_video_samples(out, imageio_ffmpeg.get_ffmpeg_exe(), frames, inputs/"mdn-flower.mp4"))
(out/"index.json").write_text(json.dumps(cases,indent=2)+"\n")
