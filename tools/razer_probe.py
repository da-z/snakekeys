"""A throwaway probe for exploring a keyboard from Python (pyusb): send one Razer frame, read the reply. Not the supported
API (that is SnakekeysKit); this is for trying commands while reverse engineering. Run as root or with the udev rule.

    import razer_probe; d = razer_probe.Dev(); print(d.xfer(0x05, 0x84, bytes([0, 0]))[8:12].hex())
"""
import usb.core, usb.util, time
VID,PID,IFACE=0x1532,0x02a7,3
class Dev:
    def __init__(s):
        s.d=usb.core.find(idVendor=VID,idProduct=PID)
        assert s.d, "keyboard not found"
        if s.d.is_kernel_driver_active(IFACE): s.d.detach_kernel_driver(IFACE)
        usb.util.claim_interface(s.d,IFACE); s.txn=0x40
    def close(s): usb.util.release_interface(s.d,IFACE)
    def pkt(s,cls,cmd,args,txn=None):
        b=bytearray(90); b[1]=(txn if txn is not None else s.txn)&0xff; s.txn+=1
        b[5]=len(args); b[6]=cls; b[7]=cmd; b[8:8+len(args)]=args
        c=0
        for x in b[2:88]: c^=x
        b[88]=c; return bytes(b)
    def xfer(s,cls,cmd,args,retries=40):
        p=s.pkt(cls,cmd,args)
        s.d.ctrl_transfer(0x21,0x09,0x0300,IFACE,p,2000)
        for _ in range(retries):
            time.sleep(0.01)
            r=bytes(s.d.ctrl_transfer(0xa1,0x01,0x0300,IFACE,90,2000))
            if r[0]!=1: break   # 1 = busy
        return r

def key_map(d):
    """idx -> HID usage, from class 2 cmd 0x8f (9 entries per page)."""
    m={}; start=1
    while start<0x60:
        r=d.xfer(2,0x8f,bytes([0,1,start]),retries=20); n=r[5]; a=r[8:8+n]
        got=0
        for i in range(2,len(a)-7,8):
            e=a[i:i+8]
            if e[1]==2 and e[2]==2: m[e[0]]=e[4]; got+=1
        if not got: break
        start=max(m)+1
    return m
def act_table(d,target,keys):
    out={}
    for k in keys:
        r=d.xfer(2,0x99,bytes([0,target,k,0,0,0,0]),retries=20)
        if r[0]==2: out[k]=(int.from_bytes(r[11:13],'big'),int.from_bytes(r[13:15],'big'))
    return out
