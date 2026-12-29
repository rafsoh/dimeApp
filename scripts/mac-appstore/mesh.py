"""Dime App Store wallpaper: a soft mesh gradient drawn from scratch (no third-party art)."""
import sys, numpy as np
from PIL import Image
W,H=2880,1800
def srgb_to_lin(c): c=c/255; return np.where(c<=0.04045,c/12.92,((c+0.055)/1.055)**2.4)
def lin_to_srgb(c): c=np.clip(c,0,1); return np.where(c<=0.0031308,c*12.92,1.055*c**(1/2.4)-0.055)*255
OPTIONS={
 # (x, y, colour) control points
 'peach-sky': [(0.0,0.0,(255,200,170)),(0.55,0.05,(255,226,200)),(1.0,0.0,(190,210,255)),
               (0.25,0.55,(250,170,190)),(0.8,0.5,(170,190,250)),
               (0.0,1.0,(255,214,160)),(0.5,1.0,(225,175,235)),(1.0,1.0,(150,200,245))],
 'aqua-violet':[(0.0,0.0,(160,225,235)),(0.5,0.0,(190,215,255)),(1.0,0.0,(215,190,250)),
               (0.3,0.5,(130,195,240)),(0.75,0.55,(185,160,245)),
               (0.0,1.0,(120,215,200)),(0.5,1.0,(150,170,245)),(1.0,1.0,(235,170,220))],
 'sunset':    [(0.0,0.0,(255,190,130)),(0.5,0.0,(255,160,140)),(1.0,0.0,(245,140,175)),
               (0.3,0.5,(255,135,120)),(0.75,0.5,(215,125,200)),
               (0.0,1.0,(250,205,150)),(0.5,1.0,(235,140,170)),(1.0,1.0,(160,130,225))],
 'mint-lemon':[(0.0,0.0,(200,240,215)),(0.5,0.0,(240,245,200)),(1.0,0.0,(185,230,240)),
               (0.3,0.5,(150,225,195)),(0.75,0.5,(205,235,175)),
               (0.0,1.0,(170,215,235)),(0.5,1.0,(150,215,200)),(1.0,1.0,(245,230,170))],
}
def make(name, seed=7, sigma=0.42):
    pts=OPTIONS[name]
    y,x=np.mgrid[0:H:2,0:W:2].astype(np.float32)
    u=x/W; v=y/H
    # gentle domain warp for an organic flow
    u2=u+0.06*np.sin(v*3.0+1.3)+0.03*np.sin(v*7+u*2)
    v2=v+0.06*np.sin(u*2.6+0.4)+0.03*np.cos(u*6-v*3)
    acc=np.zeros(u.shape+(3,)); wsum=np.zeros(u.shape)
    for (px,py,c) in pts:
        d2=((u2-px)*1.6)**2+(v2-py)**2
        w=np.exp(-d2/(2*sigma**2))**2
        acc+=w[...,None]*srgb_to_lin(np.array(c,np.float32)); wsum+=w
    img=lin_to_srgb(acc/wsum[...,None])
    im=Image.fromarray(img.astype(np.uint8)).resize((W,H),Image.BICUBIC)
    a=np.asarray(im).astype(np.float32)+np.random.default_rng(seed).normal(0,1.2,(H,W,1))  # dither, no banding
    return Image.fromarray(np.clip(a,0,255).astype(np.uint8))
if __name__=='__main__':
    names=sys.argv[2:] or list(OPTIONS)
    for n in names: make(n).save(f'{sys.argv[1]}/mesh-{n}.png')
