# OnePlayer 图标源（2026-12-06 用户选定）：Default = 默认图标，Halo / Weave = 备选。
# 依赖 shapely；在本目录运行生成 SVG，再用 `rsvg-convert -w 1024 -h 1024 X.svg -o ../X.png` 出 1024 PNG。
import math
from shapely.geometry import Polygon, LineString, box
from shapely.ops import unary_union
from shapely import affinity

def path_of(geom):
    out=[]
    for g in (geom.geoms if hasattr(geom,'geoms') else [geom]):
        out.append("M"+" L".join(f"{x:.1f},{y:.1f}" for x,y in g.exterior.coords)+"Z")
        for r in g.interiors:
            out.append("M"+" L".join(f"{x:.1f},{y:.1f}" for x,y in r.coords)+"Z")
    return " ".join(out)

def optical_shift(geom):
    # put the midpoint of bbox centre and area centroid on the canvas centre
    minx,miny,maxx,maxy=geom.bounds
    cx=((minx+maxx)/2+geom.centroid.x)/2
    cy=(miny+maxy)/2
    return 512-cx, 512-cy

BG='''<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FAFAF8"/><stop offset="1" stop-color="#EDEDEA"/></linearGradient>'''
def haze_svg(blobs, blur, dx, dy):
    ell="".join(f'<ellipse cx="{x+dx:.0f}" cy="{y+dy:.0f}" rx="{rx}" ry="{ry}" fill="{c}" fill-opacity="{o}" transform="rotate({r} {x+dx:.0f} {y+dy:.0f})"/>' for x,y,rx,ry,c,o,r in blobs)
    return f'<filter id="haze" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="{blur}"/></filter>', f'<g filter="url(#haze)">{ell}</g>'

# small, tight halo around a glyph centred at (0,0) local coords, radius ~250
HALO=[
 (-235,-130,70,105,'#FFE0A8',.55,15),
 (-225,150,85,95,'#FFB0CD',.6,-15),
 (-20,265,130,58,'#C9BDFF',.55,-8),
 (215,150,95,70,'#BDEFE0',.55,-30),
 (205,-150,90,70,'#B5E3FF',.5,30),
 (-10,-262,115,52,'#E8D6FF',.45,10),
]

COLORS='<ellipse cx="200" cy="300" rx="380" ry="320" fill="#FFD9A0"/><ellipse cx="220" cy="760" rx="360" ry="320" fill="#FFA9C9"/><ellipse cx="560" cy="930" rx="420" ry="260" fill="#C3B5FF"/><ellipse cx="880" cy="640" rx="300" ry="360" fill="#AEEBD8"/><ellipse cx="800" cy="200" rx="360" ry="300" fill="#A9DDFF"/><ellipse cx="500" cy="80" rx="380" ry="200" fill="#E3CCFF"/>'
def write(name, glyph_svg, shift, extra_defs='', halo_geom=None, halo_pad=38, halo_blur=24, halo_opacity=.75):
    hp=path_of(halo_geom.buffer(halo_pad,join_style=1))
    hdefs=(f'<filter id="haze" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="{halo_blur}"/></filter>'
           f'<filter id="soft" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="90"/></filter>'
           f'<mask id="halo" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><path transform="translate({shift[0]:.1f} {shift[1]:.1f})" d="{hp}" fill="white"/></mask>')
    hbody=f'<g filter="url(#haze)" opacity="{halo_opacity}"><g mask="url(#halo)"><g filter="url(#soft)">{COLORS}</g></g></g>'
    svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>{BG}{hdefs}{extra_defs}</defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  {hbody}
  <g transform="translate({shift[0]:.1f} {shift[1]:.1f})">{glyph_svg}</g>
</svg>'''
    open(name+'.svg','w').write(svg)

# ---------- D2: aperture play ----------
P=[(320,250),(320,774),(812,512)]
C=(sum(p[0] for p in P)/3, sum(p[1] for p in P)/3)
th=math.radians(18); k=0.30
def q(p):
    dx,dy=p[0]-C[0],p[1]-C[1]
    return (C[0]+k*(dx*math.cos(th)-dy*math.sin(th)), C[1]+k*(dx*math.sin(th)+dy*math.cos(th)))
Q=[q(p) for p in P]
big=Polygon(P).buffer(-40,join_style=1).buffer(40,join_style=1)
cuts=[]
for i in range(3):
    a,b=Q[i],Q[(i+1)%3]
    dx,dy=b[0]-a[0],b[1]-a[1]; n=math.hypot(dx,dy); dx/=n; dy/=n
    cuts.append(LineString([a,(b[0]+dx*1200,b[1]+dy*1200)]).buffer(17,cap_style=2))
pieces=big.difference(unary_union(cuts+[Polygon(Q).buffer(17,join_style=2)]))
pieces=unary_union([g.buffer(-14,join_style=1).buffer(14,join_style=1) for g in pieces.geoms])
write('OnePlayerIconDefault', f'<path fill="#0B0B0C" d="{path_of(pieces)}"/>', optical_shift(pieces), halo_geom=pieces)

# ---------- C: open ring + play ----------
ring=LineString([(512+232*math.cos(math.radians(a)),512+232*math.sin(math.radians(a))) for a in range(18,343,2)]).buffer(56,cap_style=1)
tri=Polygon([(458,418),(458,606),(622,512)]).buffer(28,join_style=1)
cg=unary_union([ring,tri])
minx,miny,maxx,maxy=cg.bounds
write('OnePlayerIconHalo', f'<path fill="#0B0B0C" fill-rule="evenodd" d="{path_of(ring)}"/><path fill="#0B0B0C" d="{path_of(tri)}"/>', (512-(minx+maxx)/2, 512-(miny+maxy)/2), halo_geom=cg)

# ---------- F: woven play (three interlaced bars) ----------
V=[(318,246),(318,778),(822,512)]          # A top-left, B bottom-left, T tip
T=Polygon(V)
w=92
def strip(i):
    a,b=V[i],V[(i+1)%3]
    # half-plane band within w of edge a-b, on the triangle side
    ex,ey=b[0]-a[0],b[1]-a[1]; n=math.hypot(ex,ey); nx,ny=-ey/n,ex/n
    c=T.centroid
    if (c.x-a[0])*nx+(c.y-a[1])*ny<0: nx,ny=-nx,-ny
    far=3000
    band=Polygon([(a[0]-ex*far/n,a[1]-ey*far/n),(b[0]+ex*far/n,b[1]+ey*far/n),
                  (b[0]+ex*far/n+nx*w,b[1]+ey*far/n+ny*w),(a[0]-ex*far/n+nx*w,a[1]-ey*far/n+ny*w)])
    return T.intersection(band)
S=[strip(i) for i in range(3)]               # 0: left edge A-B, 1: bottom edge B-T, 2: top edge T-A
rounded=T.buffer(-46,join_style=1).buffer(46,join_style=1)
S=[s.intersection(rounded) for s in S]
gap=24
over={1:0, 2:1, 0:2}   # bar over[i] lies on top of bar i at their shared corner: cyclic weave
vis=[S[i].difference(S[over[i]].buffer(gap,join_style=2)) for i in range(3)]
vis=[v.buffer(-6,join_style=1).buffer(6,join_style=1) for v in vis]
allg=unary_union(S)
sx,sy=optical_shift(allg)
write('OnePlayerIconWeave', f'<path fill="#0B0B0C" d="{path_of(unary_union(vis))}"/>', (sx,sy), halo_geom=allg)
