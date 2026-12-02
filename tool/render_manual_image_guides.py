"""Render the original diagrams used by the offline Windows image-editing guide (Pillow)."""
import os
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parents[1] / "assets/user_manual/assets"
FONTS = Path(os.environ.get("SystemRoot", "C:/Windows")) / "Fonts"
W, H, SCALE = 960, 512, 2
INK, MUTED = "#2a2928", "#615958"
PAPER, LINE, TINT = "#fffaf7", "#decec6", "#f4e9e3"
ACCENT, WHITE = "#934650", "#ffffff"


@lru_cache
def font(size, bold=False):
    return ImageFont.truetype(str(FONTS / ("msyhbd.ttc" if bold else "msyh.ttc")), size * SCALE)


class Board:
    def __init__(self, title, route):
        self.image = Image.new("RGB", (W*SCALE, H*SCALE), PAPER)
        self.draw = ImageDraw.Draw(self.image)
        self.label((28, 22), title, 30, bold=True)
        self.label((W-28, 29), route, 19, MUTED, anchor="rt")
        self.line([(28, 73), (W-28, 73)], LINE, 1)

    @staticmethod
    def box(rect):
        return tuple(round(v*SCALE) for v in rect)

    def panel(self, rect, fill=WHITE, stroke=LINE, r=14, width=1):
        self.draw.rounded_rectangle(self.box(rect), radius=r*SCALE, fill=fill, outline=stroke, width=width*SCALE)

    def label(self, pos, value, size, color=INK, bold=False, anchor="lt"):
        self.draw.text(self.box(pos), value, fill=color, font=font(size,bold), anchor=anchor)

    def line(self, points, color, width):
        self.draw.line([self.box(point) for point in points], fill=color, width=width*SCALE, joint="curve")

    def mark(self, pos, number):
        x,y = pos
        self.draw.ellipse(self.box((x-15,y-15,x+15,y+15)), fill=ACCENT, outline=WHITE,width=2*SCALE)
        self.label((x,y),str(number),17,WHITE,True,"mm")

    def button(self, rect, label, active=False):
        self.panel(rect,ACCENT if active else WHITE,ACCENT,14)
        x,y,x1,y1=rect
        self.label(((x+x1)/2,(y+y1)/2),label,18,WHITE if active else ACCENT,True,"mm")

    def preview(self, rect, blue=False, progress=0, cursor=False):
        x0,y0,x1,y1=rect
        scene,brush = cup(blue,progress)
        w,h=round((x1-x0)*SCALE),round((y1-y0)*SCALE)
        self.image.paste(scene.resize((w,h),Image.Resampling.LANCZOS), self.box((x0,y0)))
        if cursor and brush:
            x=x0+(x1-x0)*brush[0]/600
            y=y0+(y1-y0)*brush[1]/340
            self.draw.ellipse(self.box((x-12,y-12,x+12,y+12)),outline=WHITE,width=3*SCALE)
            self.draw.ellipse(self.box((x-10,y-10,x+10,y+10)),outline="#704484",width=SCALE)

    def finish(self):
        return self.image.resize((W,H),Image.Resampling.LANCZOS)


def cup(blue=False, progress=0):
    """A cup, its glaze, and a brush pass sharing a single coordinate system."""
    scene=Image.new("RGB",(600,340),"#e9dec8")
    d=ImageDraw.Draw(scene)
    d.polygon([(0,0),(152,0),(388,244),(241,244)],fill="#f7efd9")
    d.polygon([(197,0),(233,0),(474,244),(434,244)],fill="#f7efd9")
    d.rectangle((0,245,600,339),fill="#b9a386")
    d.line([(0,246),(600,246)],fill="#ab957d",width=2)
    d.ellipse((160,252,443,291),fill="#a58e74")
    d.ellipse((149,238,447,283),fill="#e1d4ba",outline="#998973",width=3)
    d.ellipse((169,244,424,273),fill="#c9b99c")
    glaze,light,edge=("#487b91","#8cb8c3","#355d70") if blue else ("#b9614c","#e39a7c","#864d3d")
    d.ellipse((340,122,436,231),fill=glaze,outline=edge,width=3)
    d.ellipse((363,145,414,207),fill="#eee4ce",outline=edge,width=3)
    shape=[(189,116),(371,116),(365,211),(352,245),(334,257),(226,257),(205,244),(195,222)]
    d.polygon(shape,fill=glaze,outline=edge,width=3)
    d.polygon([(205,133),(221,139),(228,235),(215,228)],fill=light)
    d.ellipse((189,97,371,142),fill=light,outline=edge,width=3)
    d.ellipse((201,103,360,132),fill="#6c4f40")
    d.arc((209,107,355,132),9,162,fill="#b69a77",width=3)
    d.arc((244,47,277,97),-85,80,fill="#fff6de",width=4)
    d.arc((275,30,307,80),94,250,fill="#fff6de",width=4)
    # A short zigzag lets the viewer see where a continuous brush stroke starts and ends.
    path=[(232,158),(315,158),(334,177),(225,181),(227,201),(336,200),(331,219),(240,222)]
    if progress <= 0:
        return scene,path[0]
    point=min(progress,1.0)*(len(path)-1)
    idx=min(int(point),len(path)-2)
    t=point-idx
    x=round(path[idx][0]*(1-t)+path[idx+1][0]*t)
    y=round(path[idx][1]*(1-t)+path[idx+1][1]*t)
    mask=Image.new("L",scene.size)
    m=ImageDraw.Draw(mask)
    line=path[:idx+1]+[(x,y)]
    m.line(line,fill=147,width=30,joint="curve")
    for cx,cy in line:
        m.ellipse((cx-15,cy-15,cx+15,cy+15),fill=147)
    scene.paste("#965bd9",(0,0,600,340),mask)
    return scene,(x,y)


def assistant():
    b=Board("用参考图给杯子改色","AI 助手")
    b.panel((28,92,932,396))
    b.mark((53,119),1)
    b.label((78,106),"出图模型",22,bold=True)
    b.label((202,110),"选择支持参考图的模型",17,MUTED)
    b.line([(48,148),(912,148)],LINE,1)
    b.preview((53,163,376,348))
    b.preview((584,163,907,348),blue=True)
    b.line([(410,246),(546,246),(533,235)],ACCENT,3)
    b.line([(546,246),(534,258)],ACCENT,3)
    b.label((478,275),"改杯身颜色",17,ACCENT,anchor="mt")
    b.label((215,358),"附上的原图",18,MUTED,anchor="mt")
    b.label((744,358),"返回的结果（示意）",18,MUTED,anchor="mt")
    b.mark((605,179),3)
    b.panel((28,411,932,487),TINT)
    b.mark((53,449),2)
    b.label((78,424),"添加图片",17,ACCENT,True)
    b.label((78,452),"把杯身改成蓝色，保留背景和杯子的位置。",20)
    b.button((807,428,910,471),"发送",True)
    b.finish().save(OUT/"guide-assistant-edit.png",optimize=True)


def metadata():
    b=Board("修改生成记录或导出干净副本","工具箱 / 图片元数据")
    b.panel((28,92,932,482))
    b.mark((54,119),1)
    b.label((79,105),"单张处理",23,bold=True)
    b.label((219,111),"从历史选择，或拖入图片",17,MUTED)
    b.line([(50,148),(909,148)],LINE,1)
    b.preview((50,169,386,360))
    b.label((50,375),"原图  ·  cup.png",18,bold=True)
    b.label((50,406),"移除当前图片",17,ACCENT)
    b.mark((440,171),2)
    b.label((465,158),"生成参数",22,bold=True)
    b.label((428,214),"提示词",18,MUTED)
    b.panel((509,199,899,245),PAPER)
    b.label((525,213),"ceramic cup, warm light",19)
    b.label((428,270),"种子",18,MUTED)
    b.panel((509,256,899,302),PAPER)
    b.label((525,269),"12345",19)
    b.mark((439,343),3)
    b.label((465,330),"选择副本里要保留的信息",20,bold=True)
    b.button((426,373,660,422),"写入元数据并导出",True)
    b.button((669,373,910,422),"清除元数据并导出")
    b.label((426,441),"再读入导出的 PNG 核对结果。",18,MUTED)
    b.finish().save(OUT/"guide-metadata-export.png",optimize=True)


def mask_frame(progress, stage):
    b=Board("用遮罩重绘杯身","创作 / 重绘")
    b.panel((28,91,932,484))
    b.mark((54,121),1)
    b.button((78,102,171,140),"涂抹",True)
    b.label((194,112),"扩图",18,MUTED)
    b.label((271,112),"打码",18,MUTED)
    b.preview((50,160,592,467),progress=progress,cursor=stage==1)
    b.mark((631,188),2)
    b.label((659,175),"用画笔涂过杯身",22,bold=True)
    b.label((628,227),"紫色是要重绘的范围。",18,MUTED)
    b.label((628,257),"用橡皮可擦掉多涂的部分。",18,MUTED)
    b.line([(629,309),(902,309)],LINE,1)
    b.mark((631,350),3)
    b.button((659,329,866,372),"保存遮罩",stage==2)
    b.label((628,397),"回到创作页写入目标颜色，",18,MUTED)
    b.label((628,427),"再点「生成」查看结果。",18,MUTED)
    return b.finish()


def inpaint():
    frames=[mask_frame(0,0)]+[mask_frame(i/16,1) for i in range(17)]+[mask_frame(1,2)]
    palette=frames[-1].quantize(colors=255)
    indexed=[f.quantize(palette=palette,dither=Image.Dither.NONE) for f in frames]
    indexed[0].save(OUT/"guide-inpaint-mask.gif",save_all=True,append_images=indexed[1:],
                    duration=[1600]+[150]*17+[2600],loop=0,optimize=True,disposal=1)


if __name__=="__main__":
    assistant()
    metadata()
    inpaint()
