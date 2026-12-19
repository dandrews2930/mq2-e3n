-- DPAPI in the current Windows user's context, outside the Lua install.
local ffi=require('ffi')
local win=require('update_win')
local crypt,kernel=ffi.load('crypt32'),ffi.load('kernel32')
if not pcall(ffi.typeof,'MqbSecret') then
    ffi.cdef[[
    typedef struct { uint32_t len; uint8_t *data; } MqbSecret;
    int __stdcall CryptProtectData(MqbSecret*,const wchar_t*,MqbSecret*,void*,void*,uint32_t,MqbSecret*);
    int __stdcall CryptUnprotectData(MqbSecret*,wchar_t**,MqbSecret*,void*,void*,uint32_t,MqbSecret*);
    void* __stdcall LocalFree(void*);
    ]]
end
local M={}
local function convert(fn,bytes)
    local input,out=ffi.new('MqbSecret[1]'),ffi.new('MqbSecret[1]')
    local buffer=ffi.new('uint8_t[?]',#bytes)
    ffi.copy(buffer,bytes,#bytes)
    input[0].len,input[0].data=#bytes,buffer
    local ok=fn(input,nil,nil,nil,nil,1,out)
    ffi.fill(buffer,#bytes)
    assert(ok~=0,'Windows protection failed')
    local v=ffi.string(out[0].data,out[0].len)
    ffi.fill(out[0].data,out[0].len)
    kernel.LocalFree(out[0].data)
    return v
end
function M.read(path)
    local f=assert(io.open(path,'rb'))
    local bytes=f:read(8193)
    f:close()
    assert(bytes and #bytes<=8192)
    return convert(crypt.CryptUnprotectData,bytes)
end
function M.write(path,url)
    local bytes=convert(crypt.CryptProtectData,url)
    local temp=path..'.pending'
    local f=assert(io.open(temp,'wb'))
    local ok=f:write(bytes)
    local done=f:close()
    if not ok or not done or M.read(temp)~=url then os.remove(temp) error('Could not save webhook') end
    win.replace(temp,path)
end
return M
