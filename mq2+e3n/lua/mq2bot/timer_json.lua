-- Read public timer documents without installing a JSON plugin. Only zone
-- profiles need fractional numbers for drop percentages.
local M={}
local null={}
local escapes={['"']='"',['\\']='\\',['/']='/',b='\b',f='\f',n='\n',r='\r',t='\t'}
local char,floor=string.char,math.floor
local function utf8(n)
    if n<128 then return char(n) end
    if n<2048 then return char(192+floor(n/64),128+n%64) end
    if n<65536 then return char(224+floor(n/4096),128+floor(n/64)%64,128+n%64) end
    return char(240+floor(n/262144),128+floor(n/4096)%64,128+floor(n/64)%64,128+n%64)
end
local function invalid() error('Invalid raid timer document',0) end

function M.decode(s,checkpoint,fractions)
    local i,count=1,0
    local function peek()
        i=s:find('[^ \t\r\n]',i) or #s+1
        return s:sub(i,i)
    end
    local function hex()
        local h=s:sub(i,i+3)
        if not h:match('^%x%x%x%x$') then invalid() end
        i=i+4
        return tonumber(h,16)
    end
    local function quoted()
        if s:sub(i,i)~='"' then invalid() end
        i=i+1
        local start,parts=i,{}
        while true do
            local j=s:find('["\\%c]',i)
            if not j or j-start>2048 then invalid() end
            local c=s:sub(j,j)
            if c=='"' then
                local v=s:sub(i,j-1)
                i=j+1
                if #parts==0 then return v end
                return table.concat(parts)..v
            end
            if c~='\\' then invalid() end
            parts[#parts+1]=s:sub(i,j-1)
            local esc=s:sub(j+1,j+1)
            i=j+2
            if esc=='u' then
                local n=hex()
                if n>=0xd800 and n<=0xdbff then
                    if s:sub(i,i+1)~='\\u' then invalid() end
                    i=i+2
                    local low=hex()
                    if low<0xdc00 or low>0xdfff then invalid() end
                    n=65536+(n-0xd800)*1024+low-0xdc00
                elseif n>=0xdc00 and n<=0xdfff then invalid() end
                parts[#parts+1]=utf8(n)
            else parts[#parts+1]=escapes[esc] or invalid() end
        end
    end
    local function value(depth)
        count=count+1
        if count>160000 or depth>8 then invalid() end
        if checkpoint and count%256==0 then checkpoint() end
        local c=peek()
        if c=='{' or c=='[' then
            local object=c=='{'
            local close=object and '}' or ']'
            local out={}
            i=i+1
            if peek()==close then i=i+1 return out end
            while true do
                local key
                if object then
                    peek()
                    key=quoted()
                    if out[key]~=nil or peek()~=':' then invalid() end
                    i=i+1
                else key=#out+1 end
                out[key]=value(depth+1)
                local separator=peek()
                i=i+1
                if separator==close then return out end
                if separator~=',' then invalid() end
            end
        end
        if c=='"' then return quoted() end
        if s:sub(i,i+3)=='true' then i=i+4 return true end
        if s:sub(i,i+4)=='false' then i=i+5 return false end
        if s:sub(i,i+3)=='null' then i=i+4 return null end
        local n=s:match('^%-?%d+',i)
        if not n or #n>15 or n:find('^%-?0%d') then invalid() end
        i=i+#n
        if fractions then
            local start=i-#n
            if s:sub(i,i)=='.' then
                local fraction=s:match('^%.%d+',i) or invalid()
                i=i+#fraction
            end
            if s:sub(i,i):match('[eE]') then
                local exp=s:match('^[eE][+-]?%d+',i) or invalid()
                i=i+#exp
            end
            if i-start>32 then invalid() end
            n=s:sub(start,i-1)
        end
        local number=tonumber(n)
        if not number or math.abs(number)==math.huge then invalid() end
        return number
    end
    local result=value(0)
    if peek()~='' then invalid() end
    return result
end
return M
