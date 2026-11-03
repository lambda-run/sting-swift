"""Trace our approved monochrome mark into self-contained SVG; standard library only."""
from pathlib import Path
import struct
root=Path(__file__).resolve().parents[2]
raw=Path('/tmp/sting-mark.pgm').read_bytes().split(b'\n',3)[3]
w=h=512
solid=lambda x,y: 0<=x<w and 0<=y<h and raw[y*w+x]<128
edges={}
for y in range(h):
    for x in range(w):
        if not solid(x,y): continue
        for exposed,a,b in [(not solid(x,y-1),(x,y),(x+1,y)),(not solid(x+1,y),(x+1,y),(x+1,y+1)),(not solid(x,y+1),(x+1,y+1),(x,y+1)),(not solid(x-1,y),(x,y+1),(x,y))]:
            if exposed: edges.setdefault(a,[]).append(b)
def simplify(points,epsilon=.6):
    if len(points)<3:return points
    a,b=points[0],points[-1]; dx=b[0]-a[0];dy=b[1]-a[1];den=(dx*dx+dy*dy)**.5
    ds=[abs(dy*(p[0]-a[0])-dx*(p[1]-a[1]))/den if den else ((p[0]-a[0])**2+(p[1]-a[1])**2)**.5 for p in points]
    i=max(range(len(ds)),key=ds.__getitem__)
    return simplify(points[:i+1],epsilon)[:-1]+simplify(points[i:],epsilon) if ds[i]>epsilon else [a,b]
loops=[]
while edges:
    start=next(iter(edges)); p=start;loop=[]
    while True:
        loop.append(p); following=edges[p].pop()
        if not edges[p]:del edges[p]
        p=following
        if p==start:break
    area=sum(loop[i][0]*loop[(i+1)%len(loop)][1]-loop[(i+1)%len(loop)][0]*loop[i][1] for i in range(len(loop)))/2
    if abs(area)>20:loops.append(simplify(loop+[loop[0]])[:-1])
paths=[]
for points in loops:
    mid=lambda a,b: ((a[0]+b[0])/2,(a[1]+b[1])/2)
    x,y=mid(points[-1],points[0]); commands=[f'M{x:g},{y:g}']
    for i,p in enumerate(points):
        x,y=mid(p,points[(i+1)%len(points)]);commands.append(f'Q{p[0]},{p[1]} {x:g},{y:g}')
    paths.append(' '.join(commands)+' Z')
folder=root/'assets/brand';folder.mkdir(exist_ok=True)
(folder/'sting-mark.svg').write_text('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" role="img" aria-label="Sting"><path fill="currentColor" fill-rule="evenodd" d="'+' '.join(paths)+'"/></svg>\n')
entries=[]
for key,name in [('icp4','icon_16x16.png'),('icp5','icon_32x32.png'),('ic07','icon_128x128.png'),('ic08','icon_256x256.png'),('ic09','icon_512x512.png'),('ic10','icon_512x512@2x.png'),('ic11','icon_16x16@2x.png'),('ic12','icon_32x32@2x.png'),('ic13','icon_128x128@2x.png'),('ic14','icon_256x256@2x.png')]:
    data=(folder/'Sting.iconset'/name).read_bytes();entries.append(key.encode()+struct.pack('>I',len(data)+8)+data)
data=b''.join(entries);(folder/'Sting.icns').write_bytes(b'icns'+struct.pack('>I',len(data)+8)+data)
print(f'{len(loops)} vector contours; SVG and ICNS exported')
