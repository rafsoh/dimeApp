"""Dime App Store wallpapers: layered silk-like waves, drawn from scratch (no third-party art)."""
import sys, numpy as np
from PIL import Image, ImageFilter
W,H=2880,1800
def lerp(a,b,t): return a+(b-a)*t
PALETTES={
 # sky top, sky bottom, then wave colours back to front
 'coral':  ((255,226,205),(255,190,170),[(255,160,130),(246,120,110),(232,96,120),(200,80,130),(150,60,120)]),
 'ocean':  ((205,232,255),(160,205,250),[(110,180,245),(70,150,235),(50,120,220),(40,95,195),(30,70,160)]),
 'lilac':  ((240,228,255),(215,195,250),[(190,160,245),(165,130,235),(140,105,225),(115,85,205),(90,65,180)]),
 'mint':   ((225,248,238),(185,235,215),[(130,215,190),(85,195,170),(50,170,155),(30,140,140),(20,110,120)]),
 'night':  ((40,36,80),(30,28,60),[(70,55,140),(95,60,160),(130,65,165),(80,45,130),(45,30,95)]),
}
def make(name, seed=3):
    top,bot,waves=PALETTES[name]
    y,x=np.mgrid[0:H,0:W].astype(np.float32)
    xn=x/W; yn=y/H
    t=yn[...,None]
    img=lerp(np.array(top,np.float32),np.array(bot,np.float32),t)
    rng=np.random.default_rng(seed)
    n=len(waves)
    for i,c in enumerate(waves):
        base=0.28+i*0.15
        ph=rng.uniform(0,6.28,3); fr=rng.uniform(1.2,2.6)
        curve=base+0.10*np.sin(xn*fr*np.pi+ph[0])+0.035*np.sin(xn*fr*2.7*np.pi+ph[1])+0.08*(xn-0.5)*(1 if i%2 else -1)
        d=(yn-curve)  # >0 below the edge
        edge=0.004
        mask=np.clip(d/edge+0.5,0,1)
        c=np.array(c,np.float32)
        # depth shading inside the layer: lighter at the crest, deeper further down
        shade=np.clip(d/0.25,0,1)[...,None]
        fill=lerp(c*1.08,c*0.82,shade)
        # crest highlight
        hl=np.exp(-((d-0.012)/0.012)**2)[...,None]*0.22
        fill=fill*(1-hl)+255*hl
        # soft shadow cast on the layer behind, just above the edge
        sh=(np.exp(-(np.clip(-d,0,None)/0.03)**2)*(d<0))[...,None]*0.18
        img=img*(1-sh)
        img=img*(1-mask[...,None])+fill*mask[...,None]
    im=Image.fromarray(np.clip(img,0,255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(2))
    a=np.asarray(im).astype(np.float32)+rng.normal(0,1.6,(H,W,1))
    return Image.fromarray(np.clip(a,0,255).astype(np.uint8))
if __name__=='__main__':
    out=sys.argv[1]
    for i,n in enumerate(PALETTES): make(n,seed=3+i*7).save(f'{out}/wall-{n}.png')
