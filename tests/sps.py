"""Prints the fields of an H.264 header that affect decoder delay."""
import sys
d=open(sys.argv[1],'rb').read(4000); i=4; assert d[4]&31==7; e=d.index(b'\0\0\0\1',i)
raw=d[i:e]; print(raw.hex()); r=raw.replace(b'\0\0\3',b'\0\0')
b=''.join(f'{x:08b}' for x in r); p=8
def u(n):
    global p; v=int(b[p:p+n],2); p+=n; return v
def ue():
    global p; z=0
    while b[p]=='0': z+=1; p+=1
    return u(z+1)-1
prof=u(8);con=u(8);lev=u(8);ue(); print('profile',prof,'constraints',bin(con),'level',lev)
if prof in(100,110,122,244): assert ue()==1; ue();ue();u(1); assert u(1)==0
print('log2_max_frame_num',ue()+4); t=ue(); print('poc_type',t)
if t==0: ue()
print('num_ref_frames',ue()); u(1); print('mbs',ue()+1,ue()+1)
if not u(1): u(1)
u(1)
if u(1): print('crop',ue(),ue(),ue(),ue())
if u(1):
    if u(1):
        if u(8)==255:u(32)
    if u(1):u(1)
    if u(1):
        u(4)
        if u(1):u(24)
    if u(1):ue();ue()
    if u(1):u(64);print('fixed_rate',u(1))
    n=u(1);assert not n;v=u(1);assert not v
    u(1)
    if u(1): u(1);ue();ue();ue();ue();print('reorder',ue(),'max_dec_buffering',ue())
    else: print('NO bitstream restriction')
else: print('NO VUI')
