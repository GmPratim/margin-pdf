"""Write the one-leaf Finder catalog for the Margin HFS+ distribution."""
from pathlib import Path
from struct import pack,unpack_from
import plistlib,sys
P=lambda fmt,*a:pack('>'+fmt,*a)
def num(n):return P('I',n)
def data(b):return num(len(b))+b
def tag(code,b):return P('hH',code,len(b))+b+b'\0'*(len(b)%2)
def wide(s):return P('H',len(s))+s.encode('utf-16be')
vol='Install Margin'
file='Install.tiff'
folder='.background'
def alias(created,modified,parent,cnid):
    header=P('4sHHH28pI2sHI64pI I4s4shhI2s10s',b'\0'*4,0,2,0,vol.encode(),created,b'H+',5,parent,file.encode(),cnid,modified,b'TIFF',b'\0'*4,-1,-1,0,b'\0'*2,b'\0'*10)
    assert len(header)==150
    blob=header+tag(0,folder.encode())+tag(16,P('Q',created<<16))+tag(17,P('Q',modified<<16))+tag(1,num(parent))
    blob+=tag(2,(vol+':'+folder+':'+file).encode())+tag(14,wide(file))+tag(15,wide(vol))
    blob+=tag(18,('/'+folder+'/'+file).encode())+tag(19,('/Volumes/'+vol).encode())+tag(-1,b'')
    return blob[:4]+P('H',len(blob))+blob[6:]
def record(name,key,kind,value):
    return num(len(name))+name.encode('utf-16be')+key.encode()+kind.encode()+value
def plist(key,obj):return record('.',key,'blob',data(plistlib.dumps(obj,fmt=plistlib.FMT_BINARY)))
def icon(name,x,y):
    return record(name,'Iloc','blob',data(P('4I',x,y,0xffffffff,0xffff0000)))
def catalog(link):
    window=dict(WindowBounds='{{320, 190}, {640, 460}}',ShowStatusBar=False,ShowPathbar=False,ShowToolbar=False,ShowTabView=False,ContainerShowSidebar=False,ShowSidebar=False,SidebarWidth=0,ShowPreviewPane=False)
    icons=dict(viewOptionsVersion=1,backgroundType=2,backgroundImageAlias=link,backgroundColorRed=1.,backgroundColorGreen=1.,backgroundColorBlue=1.,gridOffsetX=0.,gridOffsetY=0.,gridSpacing=100.,arrangeBy='none',iconSize=112.,textSize=13.,showIconPreview=True,showItemInfo=False,labelOnBottom=True,scrollPositionX=0.,scrollPositionY=0.)
    entries=[plist('bwsp',window),plist('icvp',icons),record('.','vSrn','long',num(1)),icon('Applications',485,187),icon('Margin.app',155,187)]
    # Bud1 allocator. Addresses exclude the four-byte version prefix.
    buf=bytearray(8196)
    def put(off,b):buf[off:off+len(b)]=b
    put(0,P('I4s7I',1,b'Bud1',2048,2048,2048,0x100c,0x87,0x200b,0))
    put(36,P('5I',2,0,len(entries),1,4096))
    root=P('5I',3,0,2048|11,32|5,4096|12)+bytes(253*4)+num(1)+b'\x04DSDB'+num(1)
    for bit in range(32):
        root+=num(1)+num(1<<bit) if 6<=bit<=10 or 13<=bit<31 else num(0)
    assert len(root)<2048
    put(2052,root)
    leaf=P('2I',0,len(entries))+b''.join(entries)
    assert len(leaf)<4096
    put(4100,leaf)
    return bytes(buf)
def patch(img):
    b=bytearray(img.read_bytes())
    # Locate the HFS+ volume header and the catalog records on the
    # newly authored image to match its actual file IDs and dates.
    hdr=next(i for i in range(1024, min(1024*1024,len(b)),512) if b[i:i+4]==b'H+\x00\x04')
    created=unpack_from('>I',b,hdr+16)[0]
    def info(name,kind):
        key=wide(name)
        i=0
        while True:
            i=b.index(key,i+1)
            j=i+len(key)
            if b[j:j+2]==P('H',kind) and b[i-6:i-4]==P('H',4+len(key)):
                return unpack_from('>I',b,i-4)[0],*unpack_from('>II',b,j+8)
    parent,cnid,modified=info(file,2)
    assert info(folder,1)[1]==parent
    start=b.index(num(1)+b'Bud1'+num(2048))
    assert b[start:start+8196]==catalog(alias(0,0,0,0))
    link=alias(created,modified,parent,cnid)
    b[start:start+8196]=catalog(link)
    img.write_bytes(b)
    print('Finder layout',start,'HFS+',hdr,'background folder',parent,'image',cnid,'volume created',created)
if __name__=='__main__':
    path=Path(sys.argv[1])
    if path.name=='.DS_Store':path.write_bytes(catalog(alias(0,0,0,0)))
    else:patch(path)
