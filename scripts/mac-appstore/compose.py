"""Place a window capture on a wallpaper at 2880x1800 with a macOS-like shadow. Output: RGB PNG, no alpha."""
import sys, numpy as np
from PIL import Image, ImageFilter, ImageDraw
W,H=2880,1800
def rounded_mask(size, r):
    m=Image.new('L',(size[0]*4,size[1]*4),0)
    ImageDraw.Draw(m).rounded_rectangle((0,0,size[0]*4-1,size[1]*4-1),r*4,fill=255)
    return m.resize(size,Image.LANCZOS)
def compose(wall, win, out, width_frac=0.84, radius=None, crop=None, dy=0.0, dark=False):
    bg=Image.open(wall).convert('RGB').resize((W,H))
    w=Image.open(win).convert('RGBA')
    if crop: w=w.crop(crop)
    if radius is not None:   # opaque capture: cut the corners ourselves
        w.putalpha(rounded_mask(w.size,radius))
    tw=int(W*width_frac); th=round(w.height*tw/w.width)
    if th>H*0.88: th=int(H*0.88); tw=round(w.width*th/w.height)
    w=w.resize((tw,th),Image.LANCZOS)
    x=(W-tw)//2; y=(H-th)//2+int(dy*H)
    a=w.getchannel('A')
    canvas=bg.convert('RGBA')
    # two-layer shadow: broad ambient + tighter contact
    for blur,off,op in ((90,40,0.42),(18,8,0.28)):
        sh=Image.new('L',(W,H),0); sh.paste(a,(x,y+off))
        sh=sh.filter(ImageFilter.GaussianBlur(blur)).point(lambda v:int(v*op))
        canvas=Image.composite(Image.new('RGBA',(W,H),(0,0,0,255)),canvas,sh)
    # hairline border like macOS windows
    edge=Image.new('RGBA',w.size,(0,0,0,0))
    ring=ImageDraw.Draw(edge)
    canvas.alpha_composite(w,(x,y))
    canvas.convert('RGB').save(out, optimize=True)
if __name__=='__main__':
    compose(*sys.argv[1:4])

def compose_with_popover(wall, win, pop, out, width_frac=0.84, pop_scale=1.25):
    """The main window with the menu bar Quick Add popover floating over its top right corner."""
    tmp=out+'.tmp.png'
    bg=Image.open(wall).convert('RGB').resize((W,H))
    w=Image.open(win).convert('RGBA'); p=Image.open(pop).convert('RGBA')
    tw=int(W*width_frac); th=round(w.height*tw/w.width)
    w=w.resize((tw,th),Image.LANCZOS)
    s=tw/2560*pop_scale; p=p.resize((round(p.width*s),round(p.height*s)),Image.LANCZOS)
    x=(W-tw)//2-60; y=(H-th)//2+30
    px=x+tw-p.width+150; py=y-70
    canvas=bg.convert('RGBA')
    def shadow(layer,lx,ly,canvas):
        a=layer.getchannel('A')
        for blur,off,op in ((90,40,0.42),(18,8,0.28)):
            sh=Image.new('L',(W,H),0); sh.paste(a,(lx,ly+off))
            sh=sh.filter(ImageFilter.GaussianBlur(blur)).point(lambda v:int(v*op))
            canvas=Image.composite(Image.new('RGBA',(W,H),(0,0,0,255)),canvas,sh)
        canvas.alpha_composite(layer,(lx,ly)); return canvas
    canvas=shadow(w,x,y,canvas); canvas=shadow(p,px,py,canvas)
    canvas.convert('RGB').save(out, optimize=True)
