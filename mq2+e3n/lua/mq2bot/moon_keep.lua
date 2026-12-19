-- Moonlit Keep. Build the static geometry only when the banner moves,
-- resizes or changes palette. All cached points are owned ImVec2 values.
local D=require('moon_skin')
local I=require('window_ui')
local ImVec2=I.vector
local M={}
local cache={}
local function build(x0,y0,w,h,sky)
    local cmds={}
    local seed=1463
    local function rand()
        seed=(seed*16807)%2147483647
        return seed/2147483647
    end
    local function point(x,y) return ImVec2(x0+x,y0+y) end
    local function add(...) cmds[#cmds+1]={...} end
    local color=D.color
    local function rect(x,y,b,t,c,a)
        add('AddRectFilled',point(x,y),point(x+b,y+t),color(c,a))
    end
    local function grad(x,y,b,t,c1,c2,c3,c4)
        add('AddRectFilledMultiColor',point(x,y),point(x+b,y+t),c1,c2,c3,c4)
    end
    local function tri(x,y,u,v,p,q,c,a)
        add('AddTriangleFilled',point(x,y),point(u,v),point(p,q),color(c,a))
    end
    local function disc(x,y,r,c,a,n)
        add('AddCircleFilled',point(x,y),r*I.scale,color(c,a),n or 32)
    end
    local function mist(x,y,r,t,a)
        local c,z=color(0xabdef0,a),color(0xabdef0,0)
        grad(x-r,y-t,r,t,z,z,c,z) grad(x,y-t,r,t,z,z,z,c)
        grad(x-r,y,r,t,z,c,z,z) grad(x,y,r,t,c,z,z,z)
    end
    for i=1,3 do
        local c,b=color(sky[i]),color(sky[i+1])
        grad(0,h*(i-1)/3,w,h/3+1,c,c,b,b)
    end
    local cx,cy,r=w*.655,h*.332,math.min(h*.167,w*.062)
    for i=28,1,-1 do disc(cx,cy,r*(1+i/9),0x85e6ff,1+(28-i)*.27,48) end
    for i=1,55 do rect(w*(.12+.88*rand()),rand()*h*.52,1,1+rand()*.5,0xe3f8ff,55+rand()*150) end
    for i=5,1,-1 do disc(cx,cy,r+i*2,0xeaffff,16,48) end
    disc(cx,cy,r,0xd9f3fa,245,48)
    for i=1,28 do
        local a,b=rand()*6.28,rand()*.87
        disc(cx+math.cos(a)*r*b,cy+math.sin(a)*r*b,r*math.min(1-b,.09+rand()*.24),0x578eac,12+rand()*38,10)
    end
    for i=1,7 do mist(rand()*w,h*(.16+rand()*.43),50+rand()*125,2+rand()*7,24+rand()*33) end
    for i,ink in ipairs({0x395b74,0x254159,0x152c41}) do
        local px,py
        for k=0,84 do
            local u=k/84
            local height=.56+.138*(i-1)-.133*math.cos(u*17+1.5*(i-1))-.051*math.cos(u*51+i-1)
                -.025*math.cos(u*107)+rand()*.055-math.max(0,u-.85)*1.85
            local x,y=u*w,h*height
            if px then
                add('AddQuadFilled',point(px,py),point(x,y),point(x,h+2),point(px,h+2),color(ink))
                if k%3==0 then tri(px,py,x,y,x-20,h,0x0a1a2a,45) end
            end
            px,py=x,y
        end
        for j=1,3 do mist(w*rand(),h*(.48+.11*i+rand()*.13),125,12,46) end
    end
    for i=1,4 do
        local x,y=w*(.48+rand()*.108),h*(.22+rand()*.14)
        tri(x-7,y-3,x-1,y-1,x,y+3,0x0c2336)
        tri(x,y+3,x+1,y-1,x+6,y-3,0x0c2336)
    end
    local s=math.min(h/155,w/540)
    local bx,by=w*.81,h*.8
    local function X(x) return bx+s*x end
    local function Y(y) return by+s*y end
    local function wall(x,y,b,t,c) rect(X(x),Y(y),s*b,s*t,c) end
    local function peak(x,y,u,v,p,q,c) tri(X(x),Y(y),X(u),Y(v),X(p),Y(q),c) end
    local stone,roof,lit=0x112338,0x09192e,0xffd287
    for i=0,3 do
        local x=-185+i*30
        wall(x,3,30,7,stone)
        wall(x,9,5,35,stone)
        peak(x+4,8,x+14,8,x+4,29,stone)
        peak(x+17,8,x+30,8,x+30,30,stone)
    end
    wall(-185,2,124,3,roof)
    for x=-185,-62,6 do wall(x,0,2,3,roof) end
    local function tower(x,y,b,t,r,light)
        local top=y-t
        wall(x-b/2,top,b,t,light and 0x223850 or stone)
        wall(x,top,b/2,t,0x0a1b2e)
        wall(x-b/2-1,top,b+2,3,roof)
        peak(x-b*.68,top,x,top-r,x+b*.68,top,roof)
        peak(x-b*.68,top,x,top-r,x-b*.15,top,0x29425b)
        wall(x-.4,top-r-5,.8,7,roof)
        for row=top+5,y-3,8 do
            for a=x-b/2+2,x+b/2-1,5 do
                if rand()>.55 then
                    if rand()>.64 then disc(X(a),Y(row),3.8,0xffb345,30,8) end
                    wall(a,row,1.4,2+rand()*1.9,lit)
                end
            end
        end
    end
    for i=-5,5 do tower(i*11,-4,8+rand()*8,22+rand()*25,12+rand()*16,true) end
    tower(-19,-10,13,53,26,false) tower(13,-13,15,64,30,false)
    tower(4,-24,12,49,24,true) tower(-4,0,26,58,31,false) tower(29,-5,12,48,31,true)
    wall(-64,-21,125,28,stone)
    for x=-64,62,6 do wall(x,-24,3,5,stone) end
    for x=-61,60,7 do wall(x,-17,2,4,rand()>.6 and lit or roof) end
    for _,x in ipairs({-54,-30,4,38,59}) do tower(x,3,10,34+rand()*10,18,false) end
    local cliff=0x091928
    wall(-64,-1,126,52,cliff)
    peak(-64,-2,-60,55,-123,55,cliff) peak(62,-2,134,55,60,55,cliff)
    for x=-65,62,6 do
        local b=rand()*10
        peak(x,b+3,x+6,b-2,x-rand()*20,57,0x132639)
    end
    for i=1,70 do
        local x=rand()*w
        if x<w*.54 or x>w*.91 then
            local t=h*(.08+rand()*.25+math.max(0,x/w-.91)*3)
            tri(x-t*.18,h+1,x,h-t*.75,x+t*.18,h+1,0x081421)
            tri(x-t*.15,h-t*.22,x,h-t*.93,x+t*.15,h-t*.22,0x081421)
            tri(x-t*.115,h-t*.48,x,h-t*1.15,x+t*.115,h-t*.48,0x081421)
        end
    end
    local dark,clear=color(0x070f19,245),color(0x070f19,0)
    grad(0,0,w*.68,h,dark,clear,clear,dark)
    grad(0,0,w*.6,h,color(0x070f19,195),clear,clear,color(0x070f19,195))
    grad(0,h*.5,w,h*.5,clear,clear,color(0x070f19,150),color(0x070f19,150))
    return {x=x0,y=y0,w=w,h=h,sky=sky,cmds=cmds,scale=I.scale,alpha=I.alpha}
end
function M.draw(x,y,w,h)
    if cache.x~=x or cache.y~=y or cache.w~=w or cache.h~=h or cache.sky~=D.sky
            or cache.scale~=I.scale or cache.alpha~=I.alpha then
        cache=build(x,y,w,h,D.sky)
    end
    I.PushClipRect(x,y,x+w,y+h,true)
    local dl=D.dl
    for _,v in ipairs(cache.cmds) do dl[v[1]](dl,unpack(v,2)) end
    I.PopClipRect()
end
return M
