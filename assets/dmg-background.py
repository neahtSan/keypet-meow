# Redraws assets/dmg-background.tiff. Needs Pillow. Run: python3 assets/dmg-background.py /tmp/bg && tiffutil -cathidpicheck /tmp/bg.png /tmp/bg@2x.png -out assets/dmg-background.tiff
# Draws the dmg window background at 2x (1200x800 for a 600x400 window).
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import math, sys
S=2; W,H=600*S,400*S
img=Image.new('RGB',(W,H))
top,bot=(255,248,236),(214,230,255)  # cream to the icon's soft blue
px=img.load()
for y in range(H):
    t=y/H; c=tuple(int(top[i]+(bot[i]-top[i])*t) for i in range(3))
    for x in range(W): px[x,y]=c
d=ImageDraw.Draw(img,'RGBA')
# soft blobs
for (cx,cy,r,col) in [(80,60,140,(255,200,140,60)),(560,360,170,(120,160,255,55)),(520,40,90,(255,170,190,50))]:
    layer=Image.new('RGBA',(W,H),(0,0,0,0)); ld=ImageDraw.Draw(layer)
    ld.ellipse([(cx-r)*S,(cy-r)*S,(cx+r)*S,(cy+r)*S],fill=col)
    img.paste(layer.filter(ImageFilter.GaussianBlur(40*S)),(0,0),layer.filter(ImageFilter.GaussianBlur(40*S)))
d=ImageDraw.Draw(img,'RGBA')
ink=(74,52,38)
def paw(x,y,s,a,rot=0):
    c=(232,146,74,a)  # the cat's orange
    d.ellipse([(x-8.5*s)*S,(y-8.5*s)*S,(x+8.5*s)*S,(y+8.5*s)*S],fill=c)
    for dx,dy in [(-11,-11),(-4,-16),(4,-16),(11,-11)]:
        r=math.radians(rot); ex=dx*math.cos(r)-dy*math.sin(r); ey=dx*math.sin(r)+dy*math.cos(r)
        d.ellipse([(x+ex*s-3.6*s)*S,(y+ey*s-4.2*s)*S,(x+ex*s+3.6*s)*S,(y+ey*s+4.2*s)*S],fill=c)
# paw trail from app (150,190) to Applications (450,190)
for i,(x,y) in enumerate([(240,205),(272,186),(304,205),(336,186)]):
    paw(x,y,0.85,110+i*35,90)
# arrow head
d.polygon([(362*S,183*S),(378*S,196*S),(362*S,209*S)],fill=(232,146,74,230))
f=lambda n,sz: ImageFont.truetype(n,sz*S)
title=f('/System/Library/Fonts/SFNSRounded.ttf',30); sub=f('/System/Library/Fonts/SFNSRounded.ttf',14)
def ctext(y,t,font,col):
    w=d.textlength(t,font=font); d.text(((W-w)/2,y*S),t,font=font,fill=col)
ctext(34,'KeyPet',title,ink)
ctext(74,'Drag the pet into Applications',sub,(*ink,170))
ctext(330,'First launch: System Settings > Privacy & Security > Open Anyway',f('/System/Library/Fonts/SFNSRounded.ttf',11),(*ink,140))
ctext(348,'Then allow KeyPet under Input Monitoring',f('/System/Library/Fonts/SFNSRounded.ttf',11),(*ink,140))
img.save(sys.argv[1]+'@2x.png'); img.resize((600,400),Image.LANCZOS).save(sys.argv[1]+'.png')
