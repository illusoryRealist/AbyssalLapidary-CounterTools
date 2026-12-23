package.path='./Mods/CounterTools/Scripts/?.lua;'..package.path
local Shop=require('shop')
local DATA='Data_17_B034672D4F65A1A6CEF7DFB95097F2B0'
local NUM='Num_18_9A541F8F48D46343BB1898BF747E488D'
local MONEY='CurrencyType_23_92DC694D4BF0E277528954BA4CB421DA'
local hook,pageClickHook,inventory,namesTable,ksl
function RegisterHook(path,fn)
    if path:match(':AfterPurchase$') then hook=fn
    elseif path:match(':ItemLine_ClickByGuid$') then pageClickHook=fn
    else error('unexpected hook '..path) end
end
ksl={name='KSL'}
function ksl:IsValid() return true end
function ksl:GetAddress() return tostring(self) end
function ksl:GetDisplayName(item)
    return {ToString=function() return (namesTable and namesTable[item.name]) or item.name end}
end
function StaticFindObject(path)
    if path=='/Script/Engine.Default__KismetSystemLibrary' then return ksl end
    return {GetGameInstanceSubsystem=function() return inventory end}
end
local function obj(name)
    local o={name=name}
    function o:IsValid() return true end
    function o:GetAddress() return tostring(self) end
    function o:GetFName() return {ToString=function() return self.name or '' end} end
    return o
end
local function param(o) return {get=function() return o end} end
local function fixture(cfg)
    Shop.update(nil)
    Shop.load(cfg or {})
    local s={desk=obj(),player=obj(),who=obj('ItemMerchant_Tea'),page=obj(),money=obj('Coin'),calls=0,paid=0,
        names={Tea='茶',Paper='纸张',Coffee='咖啡',Empty='空'}}
    local d,p,w=s.desk,s.page,obj()
    s.money.amount=100
    inventory=obj()
    namesTable=s.names
    function inventory:GetCurrencyAmount(c,out) out.Value=c.amount end
    function w:IsInViewport() return not self.closed end
    w.Page_Inventory=p
    d['WBP Character Window']=w
    s.player.ViewingCharacterWindow=true
    s.player.WBP_CharacterWindow=w
    p.WindowState=2
    p['Override Item Array']=true
    s.a={[DATA]=obj('Tea'),[NUM]=5,[MONEY]=s.money,unit=7}
    s.b={[DATA]=obj('Paper'),[NUM]=1,[MONEY]=s.money,unit=4}
    s.c={[DATA]=obj('Coffee'),[NUM]=3,[MONEY]=s.money,unit=2}
    local rows={s.a,s.b,s.c,{[NUM]=0,[DATA]=obj('Empty')}}
    p['Item Array']=rows
    if cfg and cfg.tarray then
        -- UE4SS 把 UObject 的 TArray 属性暴露为支持 # 和下标访问的 userdata。
        local u=io.tmpfile()
        debug.setmetatable(u,{
            __len=function() return #rows end,
            __index=function(_,k) return rows[k] end,
        })
        assert(type(u)=='userdata')
        p['Item Array']=u
    end
    p.Text_ItemName={GetText=function()
        local item=d.CurrentItemData and d.CurrentItemData[DATA]
        local name=item and s.names[item.name] or ''
        return {ToString=function() return name end}
    end}
    function p:ItemLine_Click(i)
        self.ItemLineIndex_Selected=i
        d.CurrentItemData=assert(self['Item Array'][i+1])
        self.WBP_NumControl=nil
    end
    function d:GetCurrentItemBuyUnitPrice(out) out.UnitPrice=self.CurrentItemData.unit end
    function p:UpdateNumControl() self.updated=true end
    function d:TryPurchase()
        s.calls=s.calls+1
        local item=self.CurrentItemData
        if item[NUM]>1 and not p.WBP_NumControl then
            local slider=obj()
            function slider:SetValue(n) self.n=n end
            function slider:GetValue() return self.n or 1 end
            p.WBP_NumControl=obj()
            p.WBP_NumControl.Slider_210=slider
            return
        end
        local n=p.WBP_NumControl and p.WBP_NumControl.Slider_210:GetValue() or 1
        assert(n>0 and item[NUM]>=n)
        local c=item[MONEY]
        if s.reject or c.amount<n*item.unit then return end
        c.amount=c.amount-n*item.unit
        item[NUM]=item[NUM]-n
        s.paid=s.paid+1
        self.PurchasedMerchantItem=item[DATA]
        p.WBP_NumControl=nil
        if not s.noReceipt then hook(param(self),param(n)) end
    end
    function s:step(action)
        if action then Shop.action(action) end
        return Shop.update(d,self.player,self.who,function()
            local text=Shop.settings()
            local f,err=load('return {'..text..'}','test','t',{})
            if not f then error('bad settings: '..tostring(err)..'\n'..text) end
            self.saved=f()
            self.savedText=text
        end)
    end
    function s:select(index,action)
        if pageClickHook then pageClickHook(param(p)) end
        p:ItemLine_Click(index)
        return self:step(action)
    end
    p:ItemLine_Click(0)
    assert(s:step())
    return s
end
local function check(name,f)
    local old=print
    print=function() end
    local ok,err=pcall(f)
    print=old
    if not ok then error(err,0) end
    print('PASS',name)
end
local function has(text,part) return text and text:find(part,1,true) ~= nil end

check('merchant main view selects items without buying and exposes no text fields',function()
    local s=fixture()
    local vm=s:step()
    assert(vm.screen=='main' and not vm.alwaysMax)
    assert(vm.info==nil and vm.message==nil and vm.hasItem==nil,'main view should contain no text or item fields')
    local paper=s:select(1)
    assert(paper.screen=='main' and paper.info==nil and paper.message==nil)
    assert(s.calls==0 and s.paid==0 and s.money.amount==100 and s.b[NUM]==1)
    s.page.WindowState=9; assert(not s:step())
    s.page.WindowState=2;s.who.name='Ore';assert(not s:step())
    s.who.name='ItemMerchant_HardwareStore';assert(s:step())
    s.page['Override Item Array']=false;assert(not s:step())
end)

check('max checkbox buys selected item at maximum stock once and remembers toggle alone',function()
    local s=fixture()
    local on=s:step('alwaysMaxOn')
    assert(on.alwaysMax and on.message==nil,on.message and 'checkbox toggle should not show text')
    assert(s.saved.shopAlwaysMax==true and s.calls==0 and s.money.amount==100)
    assert(s.saved.shopLast==nil and s.saved.shopRecords==nil and s.saved.shopSchemes==nil,
        'removed last-purchase settings are still written')
    assert(s:step().alwaysMax and s.calls==0,'turning the checkbox on must not buy the already selected item')
    local paper=s:select(1)
    assert(paper.screen=='main' and paper.message==nil)
    assert(s.calls==1 and s.paid==1 and s.b[NUM]==0 and s.money.amount==96)
    s:step()
    assert(s.calls==1 and s.paid==1,'purchase repeated on a later frame')
    local tea=s:select(0)
    assert(tea.screen=='main' and tea.message==nil)
    assert(s.calls==3 and s.paid==2 and s.a[NUM]==0 and s.money.amount==61)
    local restarted=fixture(s.saved)
    local open=restarted:step()
    assert(open.alwaysMax and restarted.calls==0 and restarted.money.amount==100)
    local stop=fixture({shopAlwaysMax=true})
    stop:step('alwaysMaxOff')
    assert(stop.saved.shopAlwaysMax==false and stop.calls==0)
    local quiet=stop:select(1)
    assert(quiet and quiet.screen=='main' and stop.calls==0 and stop.money.amount==100,'unchecked selection must not buy')
end)

check('buying a blueprint that shifts selection does not auto-buy the row newly selected by refresh',function()
    local s=fixture()
    s:step('alwaysMaxOn')
    local nativeTry=s.desk.TryPurchase
    function s.desk:TryPurchase()
        nativeTry(self)
        if self.CurrentItemData==s.b and s.b[NUM]==0 then
            -- 原版购买图纸后移除该行，并自动选中原索引上的下一件商品。
            s.page['Item Array']={s.a,s.c,{[NUM]=0,[DATA]=obj('Empty')}}
            s.page:ItemLine_Click(1)
        end
    end
    local paper=s:select(1)
    assert(paper.screen=='main' and s.paid==1 and s.calls==1 and s.b[NUM]==0 and s.money.amount==96)
    assert(s.page.ItemLineIndex_Selected==1,'refresh did not leave another row selected')
    for _=1,5 do
        local vm=s:step()
        assert(vm.screen=='main' and s.calls==1 and s.paid==1 and s.c[NUM]==3 and s.money.amount==96,
            'refresh-selected row was bought automatically')
    end
    local coffee=s:select(1)
    assert(coffee.screen=='main' and s.calls==3 and s.paid==2 and s.c[NUM]==0 and s.money.amount==90,
        'clicking the auto-selected row did not trigger max purchase')
end)
check('max checkbox only buys once after explicit selection and does not retry failed attempts',function()
    local s=fixture()
    s:step('alwaysMaxOn')
    s.money.amount=3
    local poor=s:select(1)
    assert(poor.screen=='main' and poor.message==nil)
    assert(s.calls==0 and s.a[NUM]==5 and s.b[NUM]==1 and s.money.amount==3)
    local calls=s.calls
    s:step()
    assert(s.calls==calls,'failed auto-buy retried every frame')
    s.money.amount=100
    s.a[NUM]=2
    s:select(2)
    s:select(0)
    assert(s.a[NUM]==0 and s.c[NUM]==0 and s.money.amount==80 and s.paid==2)
end)

check('buy-all confirms only the total cost and buys every item at maximum in native flow',function()
    local s=fixture()
    local confirm=s:step('buyAll')
    assert(confirm.screen=='confirm' and confirm.confirmCanPay)
    assert(confirm.confirmText=='需要 45',confirm.confirmText or '')
    assert(confirm.info==nil and confirm.message==nil)
    assert(s.calls==0 and s.money.amount==100)
    local cancel=s:step('confirmCancel')
    assert(cancel.screen=='main' and cancel.message==nil and s.calls==0 and s.money.amount==100)
    assert(s:step('buyAll').screen=='confirm')
    local paying=s:step('confirmPay')
    assert(paying.hidden and s.calls==0)
    local one=s:step()
    assert(one.hidden and s.money.amount==65 and s.a[NUM]==0)
    local two=s:step()
    assert(two.hidden and s.money.amount==61 and s.b[NUM]==0)
    local done=s:step()
    assert(done.screen=='main' and done.info==nil and done.message==nil)
    assert(s.calls==5 and s.paid==3 and s.money.amount==55)
    assert(s.a[NUM]==0 and s.b[NUM]==0 and s.c[NUM]==0)
    assert(s.page.ItemLineIndex_Selected==0,'original shelf selection was not restored')
    local calls=s.calls
    s:step();s:step();assert(s.calls==calls,'buy-all repeated after completion')
end)

check('buy-all blocks insufficient balance and stops after a mid-batch stock change without rebuy',function()
    local poor=fixture();poor.money.amount=20
    local confirm=poor:step('buyAll')
    assert(confirm.screen=='confirm' and not confirm.confirmCanPay)
    assert(confirm.confirmText=='需要 45（余额不足）',confirm.confirmText or '')
    local blocked=poor:step('confirmPay')
    assert(blocked.screen=='confirm' and blocked.message==nil and poor.calls==0)
    assert(poor:step('confirmCancel').screen=='main')

    local s=fixture();s:step('buyAll')
    s:step('confirmPay')
    local one=s:step();assert(one.hidden and s.money.amount==65 and s.a[NUM]==0)
    s.b[NUM]=0
    local fail=s:step()
    assert(fail.screen=='main' and fail.message==nil)
    assert(s.money.amount==65 and s.a[NUM]==0 and s.b[NUM]==0 and s.c[NUM]==3 and s.paid==1)
    local calls=s.calls
    s:step();assert(s.calls==calls)
end)

check('buy-all works with UE4SS TArray userdata after buying one item',function()
    local s=fixture({tarray=true})
    assert(type(s.page['Item Array'])=='userdata')
    s:step('alwaysMaxOn')
    local bought=s:select(2)
    assert(bought.screen=='main' and s.c[NUM]==0 and s.money.amount==94)
    local confirm=s:step('buyAll')
    assert(confirm.screen=='confirm' and confirm.confirmCanPay and confirm.confirmText=='需要 39',confirm.confirmText or 'no confirm')
    local paying=s:step('confirmPay')
    assert(paying.hidden)
    local one=s:step()
    assert(one.hidden and s.a[NUM]==0 and s.money.amount==59)
    local done=s:step()
    assert(done.screen=='main' and done.message==nil)
    assert(s.a[NUM]==0 and s.b[NUM]==0 and s.c[NUM]==0 and s.money.amount==55)
    assert(s.page.ItemLineIndex_Selected==2,'original selection was not restored with TArray userdata')
end)

check('purchase logs use display names and never internal asset keys',function()
    local out,old={},print
    print=function(m) out[#out+1]=m end
    local ok,err=pcall(function()
        local s=fixture()
        s.names.Tea=nil;s.names.Paper=nil
        s.page.Text_ItemName={GetText=function() return {ToString=function() return '' end} end}
        s:step('alwaysMaxOn')
        s:select(1)
        assert(#out==1 and has(out[1],'商人购买：该商品 ×1') and not has(out[1],'Paper'),out[1] or '')
        local t=fixture()
        t.page.Text_ItemName={GetText=function() return {ToString=function() return '' end} end}
        t:step('alwaysMaxOn')
        t:select(1)
        assert(#out==2 and has(out[2],'商人购买：纸张 ×1') and not has(out[2],'Paper'),out[2] or '')
    end)
    print=old
    assert(ok,err)
end)

check('native quantity popup hides panel and manual native purchases remain error-free',function()
    local s=fixture()
    s.desk:TryPurchase()
    assert(s:step().hidden and s.calls==1 and s.money.amount==100)
    s.page.WBP_NumControl.Slider_210:SetValue(2)
    s.desk:TryPurchase()
    local back=s:step()
    assert(not back.hidden and back.screen=='main')
    assert(s.money.amount==86 and s.a[NUM]==3)
end)

check('success and failure logs include purchases and batches',function()
    local out,old={},print
    print=function(m) out[#out+1]=m end
    local ok,err=pcall(function()
        local s=fixture();s:step('alwaysMaxOn');s:select(1)
        assert(#out==1 and has(out[1],'商人购买：纸张 ×1 · 4 → 余额 96'),out[1] or '')
        local batch=fixture();batch:step('buyAll');batch:step('confirmPay')
        batch:step();batch:step();batch:step()
        assert(#out==2 and has(out[2],'商人批量购买：3 种 · Coin 45 → 余额 55'),out[2] or '')
        local bad=fixture();bad.noReceipt=true;bad:step('alwaysMaxOn');bad:select(1)
        assert(#out==3 and has(out[3],'商人购买失败：') and has(out[3],'未收到购买回执'),out[3] or '')
        local fail=fixture();fail:step('buyAll');fail:step('confirmPay');fail:step();fail.b[NUM]=0;fail:step()
        assert(#out==4 and has(out[4],'商人批量购买失败（已完成 1 种）：') and has(out[4],'商品或库存已变化'),out[4] or '')
    end)
    print=old
    assert(ok,err)
end)

check('buy-all confirm labels unreadable balance without showing payable state',function()
    local s=fixture()
    function inventory:GetCurrencyAmount(c,out) out.Value=nil end
    local confirm=s:step('buyAll')
    assert(confirm.screen=='confirm' and not confirm.confirmCanPay)
    assert(confirm.confirmText=='需要 45（无法读取余额）',confirm.confirmText or '')
    assert(s:step('confirmCancel').screen=='main' and s.calls==0)
end)
