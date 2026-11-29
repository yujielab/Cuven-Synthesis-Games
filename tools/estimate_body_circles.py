import sys, os, glob, json, math
from PIL import Image, ImageDraw
src, outdir = sys.argv[1], sys.argv[2]
os.makedirs(outdir, exist_ok=True)
N=125; scale=500/N
res={}
for f in sorted(glob.glob(os.path.join(src,"*.png"))):
    im=Image.open(f).convert("RGBA")
    a=im.split()[3].resize((N,N), Image.BILINEAR)
    m=[[a.getpixel((x,y))>100 for x in range(N)] for y in range(N)]
    INF=10**9
    d=[[0 if not m[y][x] else INF for x in range(N)] for y in range(N)]
    # treat outside image as background
    for y in range(N):
        for x in range(N):
            if x in(0,N-1) or y in(0,N-1):
                if m[y][x]: d[y][x]=1
    # two-pass chamfer 3-4
    for y in range(N):
        for x in range(N):
            if d[y][x]:
                for dy,dx,c in((-1,-1,4),(-1,0,3),(-1,1,4),(0,-1,3)):
                    yy,xx=y+dy,x+dx
                    if 0<=yy<N and 0<=xx<N: d[y][x]=min(d[y][x],d[yy][xx]+c)
    for y in range(N-1,-1,-1):
        for x in range(N-1,-1,-1):
            if d[y][x]:
                for dy,dx,c in((1,1,4),(1,0,3),(1,-1,4),(0,1,3)):
                    yy,xx=y+dy,x+dx
                    if 0<=yy<N and 0<=xx<N: d[y][x]=min(d[y][x],d[yy][xx]+c)
    best=max((d[y][x],x,y) for y in range(N) for x in range(N))
    r=best[0]/3*scale; cx=(best[1]+.5)*scale; cy=(best[2]+.5)*scale
    # grow radius slightly: choose r' where >=88% of circle area is opaque
    def cov(R):
        tot=hit=0
        for y in range(N):
            for x in range(N):
                px=(x+.5)*scale; py=(y+.5)*scale
                if (px-cx)**2+(py-cy)**2<=R*R:
                    tot+=1; hit+=m[y][x]
        return hit/max(tot,1)
    R=r
    while cov(R+4)>=0.93 and R<250: R+=4
    name=os.path.basename(f)[:-4]
    res[name]={"cx":round(cx/500,3),"cy":round(cy/500,3),"r":round(R/500,3)}
    # overlay
    ov=Image.new("RGBA",(500,500),(255,255,255,255))
    ov.alpha_composite(im)
    dr=ImageDraw.Draw(ov)
    dr.ellipse([cx-R,cy-R,cx+R,cy+R],outline=(255,0,80,255),width=6)
    ov.convert("RGB").resize((200,200)).save(os.path.join(outdir,name+".png"))
json.dump(res,open(os.path.join(outdir,"circles.json"),"w"),ensure_ascii=False,indent=1)
for k,v in res.items(): print(k,v)
