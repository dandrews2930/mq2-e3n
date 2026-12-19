-- Windows support for the updater and optional Discord notifications.
-- WinHTTP performs the network I/O on its own workers. Lua polls from MQ.
local ffi=require('ffi')
local bit=require('bit')
assert(ffi.os=='Windows','Updating requires Windows LuaJIT.')
local ole,aut,kernel,crypto=ffi.load('ole32'),ffi.load('oleaut32'),ffi.load('kernel32'),ffi.load('bcrypt')
local M={}
if not pcall(ffi.typeof,'MqbHttp') then
    ffi.cdef[[
    typedef struct { uint32_t a; uint16_t b,c; uint8_t d[8]; } MqbGuid;
    typedef struct { uint16_t vt,pad[3]; union { int32_t num; void *array; void *words[2]; }; } MqbVar;
    typedef struct MqbHttp MqbHttp;
    typedef struct {
        void *unknown[2];
        uint32_t (__stdcall *Release)(MqbHttp*);
        void *dispatch[4], *proxy, *credentials;
        int (__stdcall *Open)(MqbHttp*,wchar_t*,wchar_t*,MqbVar);
        int (__stdcall *Header)(MqbHttp*,wchar_t*,wchar_t*);
        void *responseHeaders[2];
        int (__stdcall *Send)(MqbHttp*,MqbVar);
        int (__stdcall *Status)(MqbHttp*,int*);
        void *text[2];
        int (__stdcall *Body)(MqbHttp*,MqbVar*);
        void *stream,*getOption;
        int (__stdcall *SetOption)(MqbHttp*,int,MqbVar);
        int (__stdcall *Wait)(MqbHttp*,MqbVar,int16_t*);
        int (__stdcall *Abort)(MqbHttp*);
        int (__stdcall *Timeouts)(MqbHttp*,int,int,int,int);
        void *cert;
        int (__stdcall *AutoLogon)(MqbHttp*,int);
    } MqbVtable;
    struct MqbHttp { MqbVtable *v; };
    int __stdcall CoInitializeEx(void*,uint32_t);
    void __stdcall CoUninitialize(void);
    int __stdcall CoCreateInstance(const MqbGuid*,void*,uint32_t,const MqbGuid*,void**);
    wchar_t* __stdcall SysAllocString(const wchar_t*);
    void __stdcall SysFreeString(wchar_t*);
    int __stdcall SafeArrayGetUBound(void*,uint32_t,int32_t*);
    int __stdcall SafeArrayGetLBound(void*,uint32_t,int32_t*);
    int __stdcall SafeArrayAccessData(void*,void**);
    int __stdcall SafeArrayUnaccessData(void*);
    int __stdcall VariantClear(MqbVar*);
    int __stdcall MultiByteToWideChar(uint32_t,uint32_t,const char*,int,wchar_t*,int);
    int __stdcall BCryptOpenAlgorithmProvider(void**,const wchar_t*,const wchar_t*,uint32_t);
    int __stdcall BCryptHash(void*,void*,uint32_t,const char*,uint32_t,uint8_t*,uint32_t);
    int __stdcall BCryptCloseAlgorithmProvider(void*,uint32_t);
    void* __stdcall CreateFileW(const wchar_t*,uint32_t,uint32_t,void*,uint32_t,uint32_t,void*);
    int __stdcall CloseHandle(void*);
    int __stdcall MoveFileExW(const wchar_t*,const wchar_t*,uint32_t);
    uint32_t __stdcall GetFileAttributesW(const wchar_t*);
    uint32_t __stdcall GetLastError(void);
    ]]
end

local function wide(s)
    local n=kernel.MultiByteToWideChar(65001,8,s,-1,nil,0)
    assert(n>0,'Invalid UTF-8 path')
    local out=ffi.new('wchar_t[?]',n)
    assert(kernel.MultiByteToWideChar(65001,8,s,-1,out,n)>0)
    return out
end

local function check(hr,operation)
    if hr<0 then error(('%s failed (0x%08x)'):format(operation,tonumber(ffi.cast('uint32_t',hr))),0) end
end

local function var(kind,value)
    local v=ffi.new('MqbVar')
    v.vt,v.num=kind or 0,value or 0
    return v
end

local function release(r)
    r.v.Abort(r)
    r.v.Release(r)
end

local function readBody(r,limit)
    local data=ffi.new('MqbVar[1]')
    check(r.v.Body(r,data),'Read download')
    ffi.gc(data,aut.VariantClear)
    local arr=data[0].array
    assert(data[0].vt==0x2011 and arr~=nil,'Unexpected download format')
    local top,bottom=ffi.new('int32_t[1]'),ffi.new('int32_t[1]')
    check(aut.SafeArrayGetUBound(arr,1,top),'Read size')
    check(aut.SafeArrayGetLBound(arr,1,bottom),'Read size')
    local n=top[0]-bottom[0]+1
    assert(n>0 and n<=limit,'Unexpected download size')
    local bytes=ffi.new('void*[1]')
    check(aut.SafeArrayAccessData(arr,bytes),'Read bytes')
    local value=ffi.string(bytes[0],n)
    aut.SafeArrayUnaccessData(arr)
    aut.VariantClear(ffi.gc(data,nil))
    return value
end

-- WinHttp.WinHttpRequest.5.1 and IWinHttpRequest
local cls=ffi.new('MqbGuid',0x2087c2f4,0x2cef,0x4953,{0xa8,0xab,0x66,0x77,0x9b,0x67,0x04,0x95})
local iid=ffi.new('MqbGuid',0x016fe2ec,0xb2c8,0x45f8,{0xb2,0x3b,0x39,0xe5,0x3a,0x75,0x39,0x6b})
local function bstr(s)
    local p=aut.SysAllocString(wide(s))
    assert(p~=nil,'String allocation failed')
    return ffi.gc(p,aut.SysFreeString)
end

local function open(url,accept,payload)
    local ptr=ffi.new('void*[1]')
    check(ole.CoCreateInstance(cls,nil,1,iid,ptr),'Open WinHTTP')
    local r=ffi.gc(ffi.cast('MqbHttp*',ptr[0]),release)
    local v=r.v
    check(v.Timeouts(r,5000,5000,8000,12000),'Set timeouts')
    check(v.Open(r,bstr(payload and 'POST' or 'GET'),bstr(url),var(11,-1)),'Open HTTPS request')
    check(v.AutoLogon(r,2),'Disable automatic credentials')
    check(v.SetOption(r,6,var(11,0)),'Disable redirects')
    check(v.Header(r,bstr('User-Agent'),bstr(payload and 'MQ2Bot' or 'MQ2Bot-Updater')),'Set user agent')
    check(v.Header(r,bstr('Accept'),bstr(accept or '*/*')),'Set format')
    check(v.Header(r,bstr('Cache-Control'),bstr('no-cache')),'Set cache policy')
    if payload then
        check(v.Header(r,bstr('Content-Type'),bstr('application/json; charset=utf-8')),'Set format')
        local body=var(8)
        local data=bstr(payload)
        body.words[0]=data
        local status=v.Send(r,body)
        aut.SysFreeString(ffi.gc(data,nil))
        check(status,'Send HTTPS request')
    else
        check(v.Send(r,var()),'Send HTTPS request')
    end
    return r
end

function M.open(url,accept) return open(url,accept) end

-- A standalone request owns its COM initialization. The updater instead
-- holds one initialization for the lifetime of its installation lock.
local function standalone(url,payload)
    local result=ole.CoInitializeEx(nil,2)
    if result~=-2147417850 then check(result,'Initialize HTTP') end
    local ok,r=pcall(open,url,'application/json',payload)
    if not ok then
        if result>=0 then ole.CoUninitialize() end
        error(payload and 'Could not start notification' or 'Could not connect to the timer service',0)
    end
    return {http=r,com=result>=0}
end
function M.post(url,payload) return standalone(url,payload) end
function M.getJSON(url) return standalone(url) end
function M.endPost(post)
    M.close(post.http)
    if post.com then ole.CoUninitialize() end
end
M.endRequest=M.endPost

function M.close(r)
    release(ffi.gc(r,nil))
end

local function status(r)
    local done=ffi.new('int16_t[1]')
    check(r.v.Wait(r,var(3,0),done),'HTTPS request')
    if done[0]==0 then return end
    local code=ffi.new('int[1]')
    check(r.v.Status(r,code),'Read status')
    return tonumber(code[0])
end
function M.postStatus(post)
    local code=status(post.http)
    if code==429 then
        local ok,body=pcall(readBody,post.http,16384)
        return code,ok and tonumber(body:match('"retry_after"%s*:%s*([%d%.]+)')) or 60
    end
    return code
end
function M.pollJSON(request,limit)
    local code=status(request.http)
    if not code then return end
    if code~=200 then error('Timer feed HTTP '..code,0) end
    return readBody(request.http,limit)
end
function M.poll(r,limit)
    local code=status(r)
    if not code then return end
    if code~=200 then
        local why=(code==403 or code==429) and '. GitHub limit reached. Try later.' or '. Try again later.'
        error('GitHub HTTP '..code..why,0)
    end
    return readBody(r,limit)
end

function M.acquire(dir)
    local h=kernel.CreateFileW(wide(dir..'/.mq2bot-lock'),0x40000000,0,nil,4,0x04000000,nil)
    assert(h~=ffi.cast('void*',-1),'Update already running or script folder is read-only.')
    local lock=ffi.gc(h,kernel.CloseHandle)
    local result=ole.CoInitializeEx(nil,2)
    -- RPC_E_CHANGED_MODE means the calling thread already initialized COM.
    if result~=-2147417850 then check(result,'Initialize WinHTTP') end
    return {lock=lock,com=result>=0}
end

function M.release(ticket)
    if ticket.com then ole.CoUninitialize() end
    kernel.CloseHandle(ffi.gc(ticket.lock,nil))
end

function M.hash(bytes)
    local text='blob '..#bytes..'\0'..bytes
    local algo,digest=ffi.new('void*[1]'),ffi.new('uint8_t[20]')
    check(crypto.BCryptOpenAlgorithmProvider(algo,wide('SHA1'),nil,0),'Open Git hash')
    local result=crypto.BCryptHash(algo[0],nil,0,text,#text,digest,20)
    crypto.BCryptCloseAlgorithmProvider(algo[0],0)
    check(result,'Calculate Git hash')
    return (ffi.string(digest,20):gsub('.',function(c) return ('%02x'):format(c:byte()) end))
end

function M.exists(path)
    local attrs=kernel.GetFileAttributesW(wide(path))
    if attrs==0xffffffff then
        assert(kernel.GetLastError()==2,'Cannot inspect '..path)
        return false
    end
    assert(bit.band(attrs,0x410)==0,'Refusing directory or link at '..path)
    return true
end

function M.replace(from,to)
    assert(kernel.MoveFileExW(wide(from),wide(to),9)~=0,'Cannot replace '..to)
end
return M
