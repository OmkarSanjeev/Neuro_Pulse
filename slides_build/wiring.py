import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch
plt.rcParams['font.family']=['Times New Roman','Liberation Serif','DejaVu Serif']
W,H=12.0,2.6
fig=plt.figure(figsize=(W,H),dpi=220); ax=fig.add_axes([0,0,1,1]); ax.set_xlim(0,W); ax.set_ylim(0,H); ax.axis('off')
C=dict(SDA='#0B9E6E',SCL='#1F6FE0',TX='#7C3AED',RX='#D61F8C',V5='#D62828',V33='#F08C00',GND='#222222')
def box(x,y,w,h):
    ax.add_patch(FancyBboxPatch((x,y),w,h,boxstyle='round,pad=0,rounding_size=0.08',fc='white',ec='#444',lw=1.8))
# DE2 box
box(0.08,0.75,2.32,1.8)
ax.text(1.24,2.4,'DE2-115 (GPIO header)',ha='center',va='center',fontsize=12.5,fontweight='bold')
pins=[('SDA','Pin 1 · SDA'),('SCL','Pin 2 · SCL'),('TX','Pin 3 · TX'),('V33','Pin 29 · 3.3 V'),('GND','Pin 12 · GND')]
ly={}
for i,(k,t) in enumerate(pins):
    y=2.0-0.24*i; ly[k]=y
    ax.text(2.1,y,t,ha='right',va='center',fontsize=11.5)
# devices
dev=[('MAX30102 (PPG)','I²C address 0x57',['SDA','SCL','V33','GND'],['SDA','SCL','3.3V','GND']),
     ('MPU6050 #1','0x68 · AD0 → GND',['SDA','SCL','V33','GND'],['SDA','SCL','3.3V','GND']),
     ('MPU6050 #2','0x69 · AD0 → 3.3 V',['SDA','SCL','V33','GND'],['SDA','SCL','3.3V','GND']),
     ('ESP32 (UART → BLE)','9600 baud, 8N1 · TX only',['TX','GND'],['RX','GND'])]
bx=[3.3,5.55,7.8,10.05]; bw=1.8; btop=0.8
lastx={}
for d,x in zip(dev,bx):
    box(x,0.06,bw,btop-0.06)
    ax.text(x+bw/2,0.45,d[0],ha='center',va='center',fontsize=11.5,fontweight='bold')
    ax.text(x+bw/2,0.2,d[1],ha='center',va='center',fontsize=10.5,color='#444')
    for j,(k,lab) in enumerate(zip(d[2],d[3])):
        dx=x+0.25+j*0.43
        y=ly[k]
        ax.plot([dx,dx],[y,btop],color=C[k],lw=2.4,solid_capstyle='butt')
        ax.plot(dx,y,'o',color=C[k],ms=5)
        ax.plot(dx,btop,'o',color='#777',ms=4)
        ax.text(dx,btop-0.13,lab,ha='center',va='center',fontsize=9.5)
        lastx[k]=max(lastx.get(k,0),dx)
for k,y in ly.items():
    ax.plot([2.4,lastx[k]],[y,y],color=C[k],lw=2.4,solid_capstyle='butt')
    ax.plot(2.4,y,'o',color=C[k],ms=6)
ax.text(2.7,2.42,'I²C bus at 100 kHz shared by all three sensors; 4.7 kΩ pull-ups on SDA and SCL.',fontsize=12,va='center',ha='left',color='#333')
ax.text(2.7,2.2,'Dots mark connections; crossings without dots are not connected.',fontsize=12,va='center',ha='left',color='#333')
fig.savefig('img/wiring_esp32.png')
