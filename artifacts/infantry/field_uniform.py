"""Rebuild the Night 5 field uniform using the existing service pistol rig.
blender -b --factory-startup --python-exit-code 1 -P artifacts/infantry/field_uniform.py
"""
import json
import math
from pathlib import Path
import struct
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
no_bytecode = sys.dont_write_bytecode
sys.dont_write_bytecode = True
import build as base
sys.dont_write_bytecode = no_bytecode

BLEND = HERE / "infantry_beret.blend"
GLB = base.GLB_OUT.with_name("infantry_beret.glb")
RGB = base._hex
COLORS = {
    "skin": "795040", "ear": "684235", "hair": "1e1a1b", "band": "172523",
    "beret": "245749", "fold": "183f33", "gold": "e9b856", "edge": "9b7638",
    "tape": "83886b", "seam": "354838", "belt": "23242a", "buckle": "474b49",
    "boot": "25262a", "sole": "13161b", "lace": "515350", "steel": "444b54",
    "gun": "24282d", "grip": "302522", "brass": "b19258", "dark": "101315",
    "cuff": "47634a", "olive": "535c43", "knuckles": "8e5e49", "peak": "346253",
}
REGIONS = {key: (i % 8 * 128 + 18, 640 + i // 8 * 128 + 18, 92, 92)
           for i, key in enumerate(COLORS)}
REGIONS.update(face=(8, 8, 1008, 480), flag=(10, 521, 144, 96),
               name=(185, 524, 300, 81), army=(518, 524, 300, 81), badge=(867, 515, 132, 115))
HEAD = "Head"


def woodland():
    """Seamless, domain-warped fields with forked tan strokes in the green/brown islands."""
    rng = np.random.default_rng(391)
    y, x = np.mgrid[:512, :512] / 512

    def field(n, u, v):
        grid = rng.standard_normal((n, n))
        i, j = np.floor(u*n).astype(int), np.floor(v*n).astype(int)
        a, b = u*n-i, v*n-j
        a, b = a*a*(3-2*a), b*b*(3-2*b)
        lower = (1-a)*grid[j%n, i%n] + a*grid[j%n, (i+1)%n]
        upper = (1-a)*grid[(j+1)%n, i%n] + a*grid[(j+1)%n, (i+1)%n]
        return lower*(1-b) + upper*b

    u = x + .033*field(9, x, y) + .007*field(30, x, y)
    v = y + .026*field(11, x, y) + .008*field(38, x, y)
    green = field(6, u, v) + .38*field(13, u, v)
    brown = field(7, u, v) + .32*field(16, u, v)
    markings = field(13, 2*u+v, v) + .22*field(22, u, v)
    image = np.ones((512, 512, 4), dtype=np.float32)
    fabric = image[:, :, :3]
    fabric[:] = RGB("416044")
    fabric[green < -.12] = RGB("243c30")
    fabric[brown > .48] = RGB("514039")
    fabric[(green < -.61) & (brown < .53)] = RGB("1e2324")
    fabric[(markings > .84) & (green+0.6*brown > -.08)] = RGB("c4bda3")
    fabric[(green > .88) & (markings < -.28)] = RGB("9c9e7a")
    weave = .017*np.cos((x + 2*y)*math.tau*92) + rng.normal(0, .016, x.shape)
    fabric += weave[:, :, None]
    return base._save_np_image("T_Field_Woodland", image)


def portrait():
    """Paint features in cylindrical coordinates matching the sculpted facial planes."""
    rng = np.random.default_rng(15)
    atlas = np.ones((1024, 1024, 4), dtype=np.float32)
    atlas[:, :, :3] = RGB("262b22")
    y, x = np.mgrid[:506, :1024]
    angle = ((x-8)/1008 - .5)*math.tau
    x = -np.sin(angle)*87
    ax = np.abs(x)
    z = 1532+(1-(y-8)/480)*244
    face = atlas[:506, :, :3]
    face[:] = RGB("754e3d")
    front = np.clip(np.cos(angle)*3, 0, 1)

    def paint(mask, color, opacity=1):
        a = (opacity * np.clip(mask, 0, 1))[:, :, None]
        face[:] = face*(1-a) + RGB(color)*a

    def oval(xc, zc, w, h):
        return np.exp(-((ax-xc)/w)**2 - ((z-zc)/h)**2) * front

    paint(oval(34, 1621, 31, 29), "ac7056", .62)
    paint(oval(1, 1707, 43, 34), "b27b60", .49)
    paint(oval(0, 1544, 50, 13), "342a29", .66)
    paint(oval(45, 1572, 21, 31), "482f2b", .6)
    paint(oval(32, 1650, 24, 15), "372423", .91)
    paint(oval(1, 1632, 9, 34), "ad7355", .78)
    paint(oval(13, 1628, 6, 19), "4e302a", .66)
    paint(oval(0, 1608, 24, 6), "57352c", .62)
    paint(oval(12, 1609, 4.8, 2.35), "211919")
    paint(oval(0, 1619, 8, 4), "ce9677", .8)
    # Hooded eyes, sclerae, irises, catchlights and brows.
    t = (ax-32)/16
    eyelid = 1649 + .75*t
    opening = 4.65*np.maximum(0, 1-t*t)**.78
    paint((np.abs(t)<1.18)*(np.abs(z-eyelid)<opening+2.0)*front, "251918")
    eye = (np.abs(z-eyelid)<opening)*front
    paint(eye, "b59a84")
    rr = np.hypot(ax-31, z-1649.8)
    paint(eye*(rr<6.45), "241913")
    paint(eye*(rr<3.6), "0e0e12")
    paint(eye*(np.hypot(x-np.sign(x)*31-2, z-1651.5)<1.05), "fff1cb")
    paint(oval(33, 1638, 14, 1.7), "372621", .62)
    brow = 1665 + 6*np.sin((ax-12)*.061) - 2*np.cos((ax-12)*.12)
    paint((ax>10)*(ax<58)*(np.abs(z-brow)<(5.4-.053*ax))*front, "271d1c", .98)
    # Thin moustache and a defined cupid's bow.
    lip = np.maximum(0, 1-(ax/32)**2)
    seam = 1581 + 1.0*np.sin(ax*.16)
    paint(oval(13, 1593, 17, 3.4), "2d2220", .9)
    paint((z>seam)*(z<seam+6.2*lip)*front, "583332")
    paint((z<seam)*(z>seam-8.1*lip)*front, "9a5b53")
    paint((np.abs(z-seam)<1.4*lip)*front, "301d1e")
    paint(oval(5, 1577, 13, 1.8), "cc8971", .65)
    paint(oval(0, 1567, 19, 3), "422723", .76)
    paint(oval(1, 1557, 21, 7), "ab7155", .7)
    hairline = 1617 + 95*np.clip(np.cos(angle)*1.27+.10,0,1)
    paint(z>hairline, "211e1c", .98)
    face += rng.normal(0, .013, z.shape)[:, :, None]
    for key, color in COLORS.items():
        i, j, w, h = REGIONS[key]
        atlas[j-16:j+h+16, i-16:i+w+16, :3] = RGB(color)
    # Stitched right sleeve flag and two woven breast tapes.
    atlas[521:569, 10:154, :3] = RGB("e62e32")
    atlas[569:617, 10:154, :3] = RGB("f4f2df")
    base.FONT_5X7.update({
        "T": ["11111","00100","00100","00100","00100","00100","00100"],
        "N": ["10001","11001","11001","10101","10011","10011","10001"],
        "A": ["01110","10001","10001","11111","10001","10001","10001"],
    })
    for key, text in [("name","RUSDI"), ("army","TNI AD")]:
        i, j, w, h = REGIONS[key]
        atlas[j:j+h,i:i+w,:3] = RGB("8d936e")
        atlas[j+4:j+h-4:2,i+4:i+w-4:2,:3] *= .85
        base._draw_text(atlas, text, i+(w-(len(text)*6-1)*8)//2, j+12, 8, RGB("182219"))
    # Stylised gilt badge, central star, laurel branches and red field.
    v, u = np.mgrid[-1:1:115j,-1:1:132j]
    badge = atlas[515:630,867:999,:3]
    badge[:] = RGB("192922")
    r = np.hypot(u, v)
    badge[(r<.89)&(r>.81)] = RGB("c79a47")
    badge[(np.abs(u)<.38)&(v>-.33)&(v<.49-.48*np.abs(u))] = RGB("a12b23")
    for side in (-1,1):
        for n in range(7):
            a = .34+n*.31
            dx, dy = side*u-.64*np.sin(a), v-.66*np.cos(a)
            badge[((dx+.52*dy)**2/.07**2+dy**2/.133**2)<1] = RGB("efc768")
    badge[np.hypot(u, v+.36)<.24+.11*np.cos(5*np.arctan2(u,-v-.36))] = RGB("ffe9a2")
    badge[(np.abs(u)<.06)&(v>-.11)&(v<.36)] = RGB("ffd575")
    return base._save_np_image("T_Field_Details", atlas)


def weights(group):
    return {group: 1.0} if isinstance(group, str) else group


class Figure(base.MeshBuilder):
    # Material indices are temporarily region IDs while constructing the UV atlas.
    slots = ["woodland", *REGIONS]

    def loft(self, color, group, rings, x=0, y=0, n=16, square=1.0, smooth=True, rotation=None):
        rows = [(z, rx, ry, off, weights(group if len(row)==4 else row[4]))
                for row in rings for z, rx, ry, off in [row[:4]]]
        verts = self.add_loft((x,y,0), rows, self.slots.index(color), count=n, square=square,
                              smooth=smooth, rotation=rotation)
        # Include cap centres in all subsequent cross-section deformations.
        rings_only = set(verts)
        for rim in (verts[0], verts[-1]):
            centre = next(e.other_vert(rim) for e in rim.link_edges if e.other_vert(rim) not in rings_only)
            verts.append(centre)
        return verts

    def box(self, color, group, pos, size, rot=(0,0,0)):
        self.add_box(pos, size, self.slots.index(color), weights(group), rot,
                     front_uv_full=color in ("army","name","flag","badge"))

    def rod(self, color, group, a, b, width, end=None, n=8):
        w = weights(group)
        self.add_tube(a,b,width,end if end else width,self.slots.index(color),w,w,
                      count=n,segments=1,smooth=True)

    def finish(self):
        for f in self.bm.faces:
            key = self.slots[f.material_index]
            if key == "woodland":
                # Repeat camouflage with a distinct cut on each garment panel.
                p = f.calc_center_median()
                for loop in f.loops:
                    uv = loop[self.uv_layer].uv
                    if len(f.loops) == 3:
                        continue
                    if all(len(v.link_edges)==3 for v in f.verts):
                        uv[:] = (uv.x*.33+.31+p.x,uv.y*.3+.37+p.z*.12)
                        continue
                    if abs(p.x) > .175 and p.z > .86:
                        uv.x = uv.x*1.12 + (.14 if p.x > 0 else .29)
                    elif p.z < .86:
                        uv.x = uv.x*1.21 + (.04 if p.x > 0 else .19)
                    else:
                        uv.x *= 2.1
                    uv.y = .015 + (loop.vert.co.z-.18)*1.86
                continue
            i,j,w,h = REGIONS[key]
            f.material_index = 2 if key in ("brass","gold","edge","steel","buckle") else 1
            for loop in f.loops:
                uv = loop[self.uv_layer].uv
                if key == "face" and len(f.loops) > 3:
                    uv.y = (loop.vert.co.z-1.532)/.244
                uv[:] = ((i+uv.x*w)/1024, 1-(j+(1-uv.y)*h)/1024)
        return self.finalize()


def sculpt_head(m):
    neck = {"Neck":.75, "Chest":.25}
    m.loft("skin", neck, [(1.397,.085,.083,0,"Chest"),(1.468,.068,.071,.003),
                          (1.526,.061,.064,.012,"Neck"),(1.582,.071,.068,.015,HEAD)])
    # Chin, jaw, cheeks, brow and hairline. Each section is in metres.
    rows = [(1.532,.026,.032,.056),(1.539,.045,.056,.043),(1.55,.057,.068,.032),
            (1.56,.063,.077,.022),(1.569,.069,.085,.015),(1.576,.071,.089,.014),
            (1.582,.073,.091,.013),(1.587,.075,.093,.012),(1.595,.077,.096,.009),
            (1.604,.078,.098,.007),(1.609,.08,.099,.006),(1.615,.081,.100,.005),
            (1.621,.082,.101,.004),(1.632,.084,.102,.003),(1.641,.085,.101,.003),
            (1.649,.086,.101,.003),(1.655,.086,.101,.004),(1.662,.087,.102,.005),
            (1.67,.087,.102,.005),(1.683,.087,.102,.004),(1.70,.086,.10,.003),
            (1.712,.080,.092,0),(1.726,.054,.064,-.003),
            (1.74,.018,.024,-.008)]
    verts = m.loft("face", HEAD, rows, n=64, square=.91)
    for v in verts:
        x,y,z = v.co
        if y < .042:
            continue
        def g(cx,cz,w,h):
            return math.exp(-((abs(x)-cx)/w)**2 - ((z-cz)/h)**2)
        v.co.y += (.020*g(0,1.616,.016,.011) + .017*g(0,1.635,.010,.025)
                   + .011*g(.015,1.614,.009,.008) - .005*g(.034,1.649,.021,.012)
                   + .006*g(.034,1.665,.029,.009) + .005*g(.046,1.628,.021,.014)
                   + .006*g(0,1.576,.025,.004) + .005*g(0,1.587,.026,.004)
                   + .004*g(0,1.55,.027,.01))
    for s in [-1,1]:
        m.loft("skin",HEAD,[(1.598,.008,.009,0),(1.612,.015,.014,0),
               (1.641,.017,.021,-.002),(1.657,.012,.014,-.004),(1.662,.005,.009,-.004)],
               x=s*.084,y=.001,n=12)
        m.loft("ear",HEAD,[(1.613,.004,.005,0),(1.631,.007,.009,0),(1.648,.004,.007,-.004)],
               x=s*.095,y=.008,n=10)
    # Black leather binding, structured badge side and soft green wool over the right ear.
    m.loft("band",HEAD,[(1.686,.087,.101,.002),(1.692,.093,.108,.002),
           (1.707,.094,.107,.002)], n=32)
    cap = m.loft("beret",HEAD,[(1.697,.092,.106,.002),(1.708,.101,.114,.004),
        (1.735,.111,.116,.001),(1.753,.104,.109,-.001),(1.777,.083,.091,0),
        (1.792,.057,.065,.003),(1.798,.035,.034,.009)], n=36)
    for v in cap:
        x,y,z = v.co
        t = min(1, (z-1.697)/.055)
        droop = max(0, x/.11)**2
        v.co.x += (.021*droop + .008*math.sin(y*32)*droop - max(0,z-1.751)*.81)*t
        v.co.z += (-.030*droop - .22*x + .006*math.sin(y*39)*droop + .004)*t
        v.co.y += .006*math.sin(34*x-19*y)*t
    m.box("edge",HEAD,(-.044,.108,1.737),(.044,.012,.049),(-.067,0,.33))
    m.box("badge",HEAD,(-.045,.114,1.737),(.039,.006,.045),(-.067,0,.33))


def jacket(m):
    spine, chest, hips = "Spine","Chest","Hips"
    mid = {"Spine":.48, "Chest":.52}
    low = {"Hips":.70,"Spine":.30}
    m.loft("woodland",hips,[
        (.854,.186,.133,.003),(.875,.19,.137,.003),(.928,.179,.129,0),
        (.964,.170,.113,0),(1.002,.161,.114,0,low),(1.041,.164,.113,0,low),
        (1.059,.18,.124,.006,spine),(1.094,.174,.12,0,spine),(1.111,.183,.128,-.004,spine),
        (1.139,.175,.12,0,spine),(1.191,.189,.127,.003,mid),
        (1.239,.205,.133,.004,chest),(1.338,.211,.134,.006,chest),
        (1.379,.213,.124,.001,chest),(1.406,.199,.112,-.004,chest),
        (1.432,.135,.097,-.004,chest),(1.454,.074,.077,.001,chest)],
        n=24, square=.78)
    m.loft("seam",chest,[(1.416,.101,.084,0),(1.474,.081,.082,0),(1.492,.074,.078,0)])
    for side in [-1,1]:
        # Tapered collar points, shoulder tabs, buttoned bellows pockets.
        m.box("woodland",chest,(side*.059,.103,1.419),(.049,.023,.115),(.38,-side*.51,side*.18))
        m.box("seam",chest,(side*.147,.003,1.426),(.133,.072,.014),(0,side*.198,0))
        m.rod("buckle",chest,(side*.101,.003,1.425),(side*.101,.003,1.45),.011)
        rot = (0,0,-side*.215)
        m.box("woodland",chest,(side*.103,.124,1.256),(.129,.037,.120),rot)
        m.box("seam",chest,(side*.105,.142,1.292),(.139,.015,.044),rot)
        m.box("woodland",chest,(side*.105,.151,1.294),(.121,.011,.031),rot)
        m.rod("belt",chest,(side*.103,.149,1.289),(side*.103,.161,1.289),.007)
        m.box("name" if side>0 else "army",chest,(side*.098,.13,1.342),
              (.13,.026,.034),(0,0,-side*.235))
    m.box("seam",chest,(0,.137,1.29),(.027,.015,.189))
    m.box("seam",spine,(0,.122,1.138),(.028,.014,.122),(-.085,0,0))
    for z, y, bone in [(1.343,.144,chest),(1.252,.144,chest),(1.166,.129,spine),(1.091,.126,spine)]:
        m.rod("buckle",bone,(0,y-.005,z),(0,y+.005,z),.006,n=10)
    # Webbing belt, loops, pressed steel buckle and two utility pouches.
    m.loft("belt",hips,[(.966,.182,.129,0),(.971,.185,.133,0),
           (1.033,.184,.131,0),(1.04,.18,.127,0)],n=24,square=.78)
    m.box("buckle",hips,(0,.133,1.003),(.091,.018,.055))
    m.box("belt",hips,(0,.142,1.003),(.069,.009,.039))
    for s in [-1,1]:
        m.box("belt",hips,(s*.084,.12,1.002),(.021,.024,.08),(0,0,s*.23))
        m.box("belt",hips,(s*.178,-.023,.964),(.063,.09,.14),(0,s*.08,-s*.17))
        m.box("buckle",hips,(s*.203,-.021,1.003),(.023,.075,.044),(0,s*.08,-s*.17))
        m.box("dark",hips,(s*.21,-.023,.983),(.015,.027,.034))


def sleeves(m, s, side):
    upper, fore, hand = "UpperArm."+side, "Forearm."+side, "Hand."+side
    elbow = {upper:.50,fore:.50}
    # A single weighted sleeve with folds and three elbow loops.
    rows = [
        (.897,.048,.048,.043,fore),(.913,.051,.052,.04,fore),
        (.935,.061,.06,.038,fore),(.955,.054,.055,.035,fore),
        (1.035,.067,.067,.022,fore),(1.072,.072,.069,.017,fore),
        (1.093,.065,.068,.012,{upper:.18,fore:.82}),
        (1.115,.068,.069,.009,elbow),(1.136,.063,.071,.007,{upper:.82,fore:.18}),
        (1.154,.072,.078,.008),(1.173,.07,.068,.008),(1.262,.075,.076,.005),
        (1.344,.082,.086,.005),(1.379,.075,.08,.004),(1.40,.053,.057,.003),
        (1.413,.024,.026,.003)]
    for v in m.loft("woodland",upper,rows,n=16):
        z = v.co.z
        v.co.x += s*(.255 - max(0,z-1.092)*.18)
        v.co.z += .005*math.sin(37*v.co.x + z*84) if z<1.25 else 0
    m.loft("cuff",fore,[(.89,.05,.05,.042),(.924,.055,.055,.035)],x=.255*s, n=14)
    m.box("seam",fore,(s*.299,.049,.906),(.018,.048,.029))
    if s>0:
        # Right upper-arm patch, wrapped toward the front.
        m.box("band",upper,(.275,.054,1.311),(.092,.019,.066),(0,.12,-.88))
        m.box("flag",upper,(.282,.06,1.311),(.082,.01,.054),(0,.12,-.88))
    else:
        m.box("seam",upper,(-.275,.054,1.309),(.082,.018,.072),(0,-.12,.88))
        m.box("olive",upper,(-.281,.059,1.309),(.063,.012,.053),(0,-.12,.88))
    m.loft("skin", hand,[(.77,.023,.028,.056),(.782,.033,.043,.056),
                          (.825,.036,.047,.051),(.857,.031,.036,.044),
                          (.875,.035,.036,.042,{hand:.5,fore:.5}),(.908,.037,.038,.041,fore)],
           x=s*.255,n=14,square=.7)
    for i in range(4):
        z = .79+i*.017
        m.rod("knuckles",hand,(s*(.275-.003*i),.077+.002*i,z),(s*(.237+.004*i),.098,z+.002),.011,.009)
    m.rod("skin",hand,(s*.234,.06,.847),(s*.222,.094,.818),.016,.013)
    if s>0:
        m.loft("gold",fore,[(.86,.038,.04,.045),(.865,.042,.043,.045),
                            (.882,.043,.043,.042),(.886,.04,.043,.042)],x=s*.255,n=16,smooth=False)
        m.loft("edge",fore,[(.869,.044,.045,.043),(.874,.044,.045,.043)],x=s*.255,n=16)


def sidearm(m):
    hand = "Hand.R"
    m.box("grip",hand,(.255,.065,.816),(.032,.063,.123),(-.12,0,0))
    m.box("steel",hand,(.255,.14,.881),(.038,.211,.036))
    m.box("gun",hand,(.255,.152,.86),(.027,.116,.02))
    m.box("gun",hand,(.255,.122,.83),(.016,.083,.009))
    m.box("gun",hand,(.255,.162,.844),(.009,.016,.029))
    m.box("gun",hand,(.255,.118,.843),(.01,.009,.026),(.26,0,0))
    m.rod("gun",hand,(.255,.24,.881),(.255,.258,.881),.013,n=14)
    m.rod("dark",hand,(.255,.256,.881),(.255,.26,.881),.008,n=12)
    for y in [.107,.23]:
        m.box("gun",hand,(.255,y,.902),(.012,.012,.012))
    for i in range(5):
        m.box("gun",hand,(.255,.056+i*.009,.884),(.043,.004,.023),(.2,0,0))


def trousers(m, s, side):
    thigh, shin, foot = "Thigh."+side, "Shin."+side, "Foot."+side
    knee = {thigh:.50,shin:.50}
    x = s*.105
    pants = [
        (.213,.067,.071,.003,shin),(.243,.072,.076,.006,shin),
        (.267,.083,.088,.004,shin),(.282,.081,.087,.009,shin),
        (.298,.074,.078,.004,shin),(.321,.085,.089,.005,shin),
        (.355,.077,.081,.001,shin),(.404,.081,.081,-.005,shin),
        (.429,.086,.085,.001,shin),(.45,.079,.088,.004,{shin:.84,thigh:.16}),
        (.476,.087,.093,.009,knee),(.498,.089,.093,.01,{shin:.15,thigh:.85}),
        (.516,.085,.086,.002),(.546,.098,.093,-.005),(.58,.09,.1,.001),
        (.698,.101,.105,.001),(.767,.104,.107,.002),
        (.826,.105,.11,.003,{thigh:.86,"Hips":.14}),
        (.893,.097,.105,.002,{thigh:.4,"Hips":.6}),(.938,.081,.095,.001,"Hips")]
    for v in m.loft("woodland",thigh,pants,x=x,n=16):
        if .241 < v.co.z < .59:
            v.co.z += .009*math.cos(22*v.co.x+v.co.z*60)
    # Gusseted cargo pocket and overlapping storm flap.
    m.box("woodland",thigh,(x+s*.092,.014,.694),(.042,.154,.19),(0,s*.036,0))
    m.box("seam",thigh,(x+s*.113,.014,.755),(.018,.166,.06))
    m.box("woodland",thigh,(x+s*.123,.014,.76),(.009,.148,.046))
    m.rod("belt",thigh,(x+s*.123,.01,.751),(x+s*.131,.01,.751),.008)
    m.loft("boot",foot,[(.022,.072,.144,.047),(.048,.075,.147,.047),
        (.073,.074,.142,.046),(.092,.072,.125,.033),(.107,.069,.099,.016),
        (.134,.063,.073,.006,{foot:.5,shin:.5}),(.192,.066,.073,.003,shin),
        (.237,.072,.077,.002,shin),(.248,.072,.076,.002,shin)],
        x=x,n=16,square=.68)
    m.loft("sole",foot,[(0,.075,.147,.047),(.01,.078,.152,.047),
           (.033,.078,.152,.047),(.038,.074,.149,.047)],x=x,n=16,square=.64,smooth=False)
    for i in range(6):
        z = .129+i*.0185
        y = .073
        group = shin if i>0 else {shin:.55,foot:.45}
        m.rod("lace",group,(x-.04,y,z-.007),(x+.04,y,z+.007),.0045,n=6)
        m.rod("lace",group,(x-.04,y-.001,z+.007),(x+.04,y-.001,z-.007),.004,n=6)


def main():
    if not bpy.app.background:
        raise RuntimeError("Use a new background Blender process for this build")
    assert bpy.ops.wm.read_factory_settings(use_empty=True)=={"FINISHED"}
    bpy.context.scene.unit_settings.system = "METRIC"
    details = portrait()
    materials = [base.make_material("M_Field_Cotton",roughness=.87,base_img=woodland()),
                 base.make_material("M_Field_Kit",roughness=.65,base_img=details),
                 base.make_material("M_Field_Metal",roughness=.34,metallic=.53,base_img=details)]
    m = Figure("SK_Beret_Infantry",materials)
    sculpt_head(m)
    jacket(m)
    m.loft("woodland","Hips",[(.774,.112,.093,0),(.816,.165,.12,0),(.91,.181,.129,0)])
    for s, side in [(-1,"L"),(1,"R")]:
        sleeves(m,s,side)
        trousers(m,s,side)
    sidearm(m)
    m.bm.normal_update()
    obj = m.finish()
    rig = base.build_armature(obj)
    rig.name = rig.data.name = "InfantryRig"
    base.build_animations(rig)
    bpy.context.scene.frame_set(0)
    bpy.context.view_layer.update()
    print("FIELD",len(obj.data.polygons), tuple(round(v,4) for v in obj.dimensions))
    if "--preview-only" in sys.argv:
        return
    bpy.context.preferences.filepaths.save_version = 0
    assert bpy.ops.wm.save_as_mainfile(filepath=str(BLEND)) == {"FINISHED"}
    result = bpy.ops.export_scene.gltf(filepath=str(GLB), export_format="GLB",
        export_yup=True,export_skins=True,export_animations=True,export_animation_mode="NLA_TRACKS",
        export_materials="EXPORT",export_texcoords=True,export_normals=True,
        export_def_bones=True,export_rest_position_armature=True)
    assert result == {"FINISHED"}
    raw = GLB.read_bytes()
    doc = json.loads(raw[20:20+struct.unpack_from("<I",raw,12)[0]])
    clips = [a["name"] for a in doc["animations"]]
    assert set(clips)=={"Walk","Aim","Shoot","Fall"} and len(doc["skins"])==1
    tris = sum(doc["accessors"][p["indices"]]["count"]//3 for p in doc["meshes"][0]["primitives"])
    print("GLB",len(raw),"bytes",tris,"triangles",len(doc["skins"][0]["joints"]),"joints",
          len(doc["materials"]),"materials",len(doc["images"]),"textures",clips)


if __name__ == "__main__":
    main()
