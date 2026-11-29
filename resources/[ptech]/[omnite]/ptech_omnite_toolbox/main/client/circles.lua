local C=SeatingClient
local prefix='ptech_omnite_toolbox:circle:'
local points,warnings={},{}
local manager,accessing,loggedOut=nil,false,false
local previewBlip, hintText
local appearanceEditing=false
local managementAdmin=false
local visualization=false
local visualizationBlips={}
local labelsVisible=false
local function showAreaLabels(labels)
    if #labels>0 or labelsVisible then
        SendNUIMessage({action='areaLabels',labels=labels})
    end
    labelsVisible=#labels>0
end
local function kindLabel(p) return p.kind=='npc_repellent' and '人除けサークル' or 'スターターサークル' end
local function tierLabel(p) return p.tier=='high' and '高級エリア' or '低級エリア' end
-- 自然発生NPCだけを、発生地点のXY円形判定で生成前に止めます。
AddEventHandler('populationPedCreating',function(x,y)
    if loggedOut then return end
    for _,p in pairs(points) do
        if p.kind=='npc_repellent' and p.enabled and (x-p.center.x)^2+(y-p.center.y)^2<=p.radius^2 then
            CancelEvent()
            return
        end
    end
end)
local function hint(text)
    if text==hintText then return end
    if text then lib.showTextUI(text,{position='bottom-center'})
    elseif hintText then lib.hideTextUI() end
    hintText=text
end
local function clearPreview()
    if previewBlip then RemoveBlip(previewBlip) previewBlip=nil end
end
local function radiusBlip(p,colour,alpha)
    local b=AddBlipForRadius(p.center.x+0.0,p.center.y+0.0,p.center.z+0.0,p.radius+0.0)
    SetBlipColour(b,colour)
    SetBlipAlpha(b,alpha)
    SetBlipAsShortRange(b,false)
    SetBlipDisplay(b,4)
    return b
end
local function areaColour(p)
    if not p.enabled then return 40,160,160,160 end
    if p.kind~='npc_repellent' then return 3,80,180,255 end
    if p.tier=='high' then return 1,255,80,80 end
    return 5,255,220,80
end
local function areaLabel(p)
    return ('%s / %s%s / %s'):format(p.name,kindLabel(p),p.kind=='npc_repellent' and ('・'..tierLabel(p)) or '',p.enabled and '有効' or '無効')
end
local function clearVisualization()
    showAreaLabels({})
    for _,handle in ipairs(visualizationBlips) do RemoveBlip(handle) end
    visualizationBlips={}
end
local function refreshVisualization()
    clearVisualization()
    if not visualization or loggedOut then return end
    for _,p in pairs(points) do
        local colour=areaColour(p)
        visualizationBlips[#visualizationBlips+1]=radiusBlip(p,colour,Config.Circles.blipAlpha)
        local handle=AddBlipForCoord(p.center.x+0.0,p.center.y+0.0,p.center.z+0.0)
        SetBlipSprite(handle,1)
        SetBlipColour(handle,colour)
        SetBlipScale(handle,0.65)
        SetBlipDisplay(handle,4)
        SetBlipAsShortRange(handle,false)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(areaLabel(p))
        EndTextCommandSetBlipName(handle)
        visualizationBlips[#visualizationBlips+1]=handle
    end
end
local travellingPed
local bucket=0
local access
local targetZones={}
local function removeTargets()
    for _,zone in pairs(targetZones) do exports.ox_target:removeZone(zone) end
    targetZones={}
end
local function call(action,...)
    local ok,result=pcall(lib.callback.await,prefix..action,false,...)
    if not ok or not result then C.notify('サーバーから応答がありません。') return end
    if not result.ok then C.notify(result.message or '操作できませんでした。') return end
    return result
end
local function finish()
    clearPreview()
    hint(nil)
    manager=nil
    accessing=false
    C.circleManaging=false
end
local function update(state,newBucket)
    removeTargets()
    local old=points
    points,bucket=state or {},newBucket or 0
    for id in pairs(warnings) do
        if not points[id] or not points[id].enabled or not old[id] or old[id].revision~=points[id].revision then warnings[id]=nil end
    end
    if manager and manager.bucket~=bucket then lib.hideContext(false) lib.closeInputDialog() finish() end
    for id,p in pairs(points) do
        if not loggedOut and p.kind~='npc_repellent' then
            local pointId=id
            targetZones[id]=exports.ox_target:addBoxZone({
                -- Captured coordinates are the player's origin, about a metre above the floor.
                -- Include the visible ground marker so a raycast onto the floor hits the zone.
                coords=vec3(p.center.x,p.center.y,p.center.z-0.5),
                size=vec3(2.0,2.0,3.0),rotation=0.0,drawSprite=true,
                options={{name=prefix..'access:'..id,label=p.name..'：アクセス',icon='fa-solid fa-circle-dot',
                    distance=Config.Circles.interactDistance,
                    canInteract=function()
                        local point=points[pointId]
                        return not loggedOut and not appearanceEditing and point~=nil and not manager and not accessing
                            and (point.kind~='npc_repellent' or managementAdmin)
                            and not C.busy() and not C.placing and not C.managing and C.canStart()
                    end,
                    onSelect=function()
                        local point=points[pointId]
                        if not point or loggedOut or #(GetEntityCoords(PlayerPedId())-vec3(point.center.x,point.center.y,point.center.z))>Config.Circles.interactDistance then return end
                        access(pointId)
                    end,
                }},
            })
        end
    end
    refreshVisualization()
end
local function escape(id)
    local input=lib.inputDialog('脱出パスワード',{{type='input',label='脱出パスワード',password=true,required=true,maxLength=32}})
    if input then call('escape',id,input[1]) end
end
local showDraft,showList
local function clone(p) return json.decode(json.encode(p)) end
local function coordinateText(p)
    return ('%.2f, %.2f, %.2f / %.1f°'):format(p.x,p.y,p.z,p.heading)
end
showDraft=function()
    local m=manager
    if not m then return end
    m.capture=nil
    local p=m.draft
    clearPreview()
    previewBlip=radiusBlip(p,5,Config.Circles.blipAlpha)
    local function again() if manager==m then showDraft() end end
    local options={}
    if p.id and p.kind~='npc_repellent' then options[#options+1]={title='脱出パスワード',onSelect=function()
        escape(p.id)
        if manager==m then finish() end
    end} end
    if p.kind=='npc_repellent' then
        options[#options+1]={title='サークルの設定',description=('%s / 半径 %.1fm / %s'):format(p.name,p.radius,tierLabel(p)),onSelect=function()
            local input=lib.inputDialog('人除けサークルの設定',{
                {type='input',label='名前',default=p.name,required=true,minLength=1,maxLength=64},
                {type='number',label='半径（m）',default=p.radius,required=true,min=2,max=Config.Circles.maxRadius},
                {type='select',label='人除けの種類',default=p.tier or 'low',required=true,options={
                    {value='low',label='低級エリア：NPCの出現を防ぐ'},
                    {value='high',label='高級エリア：出現防止＋入ったNPCを車ごと削除'},
                }},
                {type='checkbox',label='有効化',checked=p.enabled},
            })
            if manager~=m then return end
            if input then p.name,p.radius,p.tier,p.enabled=input[1],input[2],input[3],input[4]==true end
            again()
        end}
    else
    options[#options+1]={title='サークルの設定',description=('%s / 半径 %.1fm / %d秒'):format(p.name,p.radius,p.delay),onSelect=function()
        local input=lib.inputDialog('サークルの設定',{
            {type='input',label='名前',default=p.name,required=true,minLength=1,maxLength=64},
            {type='number',label='半径（m）',default=p.radius,required=true,min=2,max=Config.Circles.maxRadius},
            {type='input',label='範囲外で表示するメッセージ（{seconds} は残り秒数）',default=p.message,maxLength=256},
            {type='number',label='連れ戻すまでの秒数',default=p.delay,required=true,min=0,max=Config.Circles.maxDelay,precision=0},
            {type='checkbox',label='有効化',checked=p.enabled},
        })
        if manager~=m then return end
        if input then p.name,p.radius,p.message,p.delay,p.enabled=input[1],input[2],input[3] or '',input[4],input[5]==true end
        again()
    end}
    end
    local locations={{key='center',label='編集ポイント・サークル中心'}}
    if p.kind~='npc_repellent' then locations[#locations+1]={key='destination',label='連れ戻し先'} end
    for _,item in ipairs(locations) do
        local key,label=item.key,item.label
        options[#options+1]={title=label..'を指定',description=coordinateText(p[key]),onSelect=function()
            if manager~=m then return end
            m.capture=key
            C.notify('指定する場所に移動してE。Escで戻ります。')
        end}
    end
    options[#options+1]={title=p.enabled and '無効化して保存' or '有効化して保存',onSelect=function()
        local input=clone(p)
        input.enabled=not p.enabled
        if call('save',input) then finish() C.notify('サークルを更新しました。') else again() end
    end}
    options[#options+1]={title='保存',onSelect=function()
        if call('save',p) then finish() C.notify('サークルを保存しました。') else again() end
    end}
    if p.id then options[#options+1]={title='削除',onSelect=function()
        local answer=lib.alertDialog({header='サークルの削除',content=p.name..'を削除しますか？',cancel=true})
        if manager~=m then return end
        if answer=='confirm' and call('delete',p.id,p.revision) then finish() else again() end
    end} end
    lib.registerContext({id='omnite_circle_edit',title=kindLabel(p)..'の編集',options=options,onExit=finish})
    lib.showContext('omnite_circle_edit')
end
showList=function()
    local m=manager
    local result=call('list')
    if manager~=m then return end
    if not result or not result.admin then
        if result then visualization=false clearVisualization() end
        finish() return
    end
    managementAdmin=result.admin==true
    m.bucket=result.bucket
    update(result.points,result.bucket)
    local options={}
    for _,kind in ipairs({'starter','npc_repellent'}) do
    local circleKind=kind
    options[#options+1]={title=kindLabel({kind=circleKind})..'を設置',onSelect=function()
        local result=call('capture')
        if manager~=m then return end
        if not result then showList() return end
        m.draft={kind=circleKind,name=kindLabel({kind=circleKind}),center=result.point,destination=clone(result.point),radius=50.0,delay=10,
            message='範囲外です。{seconds}秒後に連れ戻されます。',enabled=false}
        if circleKind=='npc_repellent' then
            m.draft.tier='low'
            m.draft.destination,m.draft.delay,m.draft.message=nil,nil,nil
        end
        showDraft()
    end}
    end
    options[#options+1]={title='エリア可視化モード：'..(visualization and 'ON' or 'OFF'),icon='eye',
        description='自分だけに全エリアの名前と範囲を表示。青：スターター／黄：低級／赤：高級／灰：無効',onSelect=function()
            if manager~=m then return end
            visualization=not visualization
            refreshVisualization()
            C.notify('エリア可視化モードを'..(visualization and 'ON' or 'OFF')..'にしました。')
            showList()
        end}
    local entries={}
    for _,p in pairs(points) do entries[#entries+1]=p end
    table.sort(entries,function(a,b) return tonumber(a.id)<tonumber(b.id) end)
    for _,p in ipairs(entries) do
        local entry=p
        options[#options+1]={title=entry.name,description=kindLabel(entry)..(entry.kind=='npc_repellent' and (' / '..tierLabel(entry)) or '')..' / '..(entry.enabled and '有効' or '無効'),onSelect=function()
            if manager~=m then return end
            m.draft=clone(entry)
            showDraft()
        end}
    end
    lib.registerContext({id='omnite_circle_list',title='サークルエリアの管理',options=options,onExit=finish})
    lib.showContext('omnite_circle_list')
end
function C.openCircles()
    if manager or accessing or C.busy() or C.placing or C.managing or not C.canStart() then return end
    manager={bucket=bucket}
    C.circleManaging=true
    showList()
end
access=function(id)
    if loggedOut or accessing or manager or C.busy() or C.placing or C.managing or not C.canStart() then return end
    accessing=true
    C.circleManaging=true
    local result=call('list')
    if not accessing then return end
    local p=result and result.points[id]
    if not p then finish() return end
    if result.admin then
        manager={bucket=result.bucket,draft=clone(p)}
        accessing=false
        showDraft()
    else
        escape(id)
        finish()
    end
end
RegisterNetEvent(prefix..'state',update)
RegisterNetEvent(prefix..'warning',function(id,active,message,seconds)
    if active then warnings[id]={message=message,deadline=GetGameTimer()+seconds*1000} else warnings[id]=nil end
end)
RegisterNetEvent(prefix..'clearWarnings',function() warnings={} end)
RegisterNetEvent(prefix..'travel',function(d)
    if loggedOut then return end
    lib.hideContext(false)
    lib.closeInputDialog()
    finish()
    C.teleporting=true
    local ped=PlayerPedId()
    travellingPed=ped
    FreezeEntityPosition(ped,true)
    local ok,err=xpcall(function()
        DoScreenFadeOut(150)
        local deadline=GetGameTimer()+750
        while not IsScreenFadedOut() and GetGameTimer()<deadline do Wait(0) end
        ClearPedTasksImmediately(ped)
        RequestCollisionAtCoord(d.x,d.y,d.z)
        SetEntityCoordsNoOffset(ped,d.x,d.y,d.z,false,false,false)
        SetEntityHeading(ped,d.heading)
        deadline=GetGameTimer()+5000
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer()<deadline do
            RequestCollisionAtCoord(d.x,d.y,d.z) Wait(0)
        end
    end,debug.traceback)
    FreezeEntityPosition(ped,false)
    travellingPed=nil
    DoScreenFadeIn(150)
    C.teleporting=false
    if not ok then print('[Toolbox] Circle travel: '..tostring(err)) end
end)
local appearancePendingUntil=0
local function appearanceCircle(c)
    for id,p in pairs(points) do
        if p.kind~='npc_repellent' and p.enabled and (c.x-p.center.x)^2+(c.y-p.center.y)^2<=p.radius^2 then return id end
    end
end
local function canCustomize()
    return not loggedOut and not appearanceEditing and not manager and not accessing and not C.busy() and not C.placing
        and not C.managing and C.canStart() and not IsNuiFocused() and GetGameTimer()>=appearancePendingUntil
end
local function openAppearance(id,faceCodes)
    if not canCustomize() then return end
    appearancePendingUntil=GetGameTimer()+2000
    if GetResourceState('illenium-appearance')~='started' then
        C.notify('illenium-appearance が起動していません。') return
    end
    local result=call('appearance',id)
    local p=points[id]
    local c=GetEntityCoords(PlayerPedId())
    if not result then return end
    if loggedOut or not p or not p.enabled or IsNuiFocused()
        or (c.x-p.center.x)^2+(c.y-p.center.y)^2>p.radius^2 or not C.canStart() then
        C.notify('初期キャラ設定を開ける状態ではありません。サークル内で立って操作してください。')
        return
    end
    hint(nil)
    if faceCodes then
        lib.registerContext({id='omnite_circle_face_codes',title='整形',options={
            {title='顔コードを発行',event='illenium-appearance:client:generateFaceCode'},
            {title='顔コードを読み込み',event='illenium-appearance:client:importFaceCode'},
        }})
        lib.showContext('omnite_circle_face_codes')
    else
        appearanceEditing=true
        local ok,err=pcall(function()
            exports['illenium-appearance']:startPlayerCustomization(function(appearance)
                appearanceEditing=false
                if appearance and not loggedOut then
                    TriggerServerEvent('illenium-appearance:server:saveAppearance',appearance)
                end
            end,{
                ped=true,headBlend=true,faceFeatures=true,headOverlays=true,components=true,props=true,
                componentConfig={masks=true,upperBody=true,lowerBody=true,bags=true,shoes=true,
                    scarfAndChains=true,bodyArmor=true,shirts=true,decals=true,jackets=true},
                propConfig={hats=true,glasses=true,ear=true,watches=true,bracelets=true},
                tattoos=false,enableExit=true,hasTracker=false,automaticFade=true,
            })
        end)
        if not ok then
            appearanceEditing=false
            print('[Toolbox] Character customization: '..tostring(err))
            C.notify('初期キャラ設定を開けませんでした。F8ログを確認してください。')
        end
    end
end
local function warningLines()
    local lines={}
    for _,w in pairs(warnings) do
        local seconds=math.max(0,math.ceil((w.deadline-GetGameTimer())/1000))
        lines[#lines+1]=(w.message:gsub('{seconds}',tostring(seconds)))..(' [%d秒]'):format(seconds)
    end
    return lines
end
CreateThread(function()
    while true do
        local wait=250
        local areaLabels={}
        local hints=warningLines()
        if not loggedOut then
            local c=GetEntityCoords(PlayerPedId())
            for id,p in pairs(points) do
                local d=#(c-vec3(p.center.x,p.center.y,p.center.z))
                if visualization and d<=p.radius+Config.Circles.visualizationDistance then
                    wait=0
                    local _,r,g,b=areaColour(p)
                    local z=p.center.z-0.95
                    for segment=0,63 do
                        local a,nextAngle=segment*math.pi/32,(segment+1)*math.pi/32
                        DrawLine(p.center.x+math.cos(a)*p.radius,p.center.y+math.sin(a)*p.radius,z,
                            p.center.x+math.cos(nextAngle)*p.radius,p.center.y+math.sin(nextAngle)*p.radius,z,r,g,b,220)
                    end
                    if d<=Config.Circles.visualizationDistance then
                        local visible,x,y=GetScreenCoordFromWorldCoord(p.center.x,p.center.y,p.center.z+0.85)
                        if visible then
                            areaLabels[#areaLabels+1]={x=x,y=y,text=areaLabel(p)..(' / 半径 %.1fm'):format(p.radius)}
                        end
                    end
                end
                if p.kind~='npc_repellent' and d<Config.Circles.markerDistance then
                    wait=0
                    DrawMarker(1,p.center.x,p.center.y,p.center.z-0.95,0,0,0,0,0,0,0.8,0.8,0.15,255,100,100,160,false,false,2,false,nil,nil,false)
                end
            end
            local appearanceId=appearanceCircle(c)
            local m=manager
            if m and m.capture then
                wait=0
                local p=m.draft
                -- Preview the selected radius on the ground while capturing.
                local center=m.capture=='center' and c or p.center
                for i=0,63 do
                    local a,b=i*math.pi/32,(i+1)*math.pi/32
                    DrawLine(center.x+math.cos(a)*p.radius,center.y+math.sin(a)*p.radius,center.z,
                        center.x+math.cos(b)*p.radius,center.y+math.sin(b)*p.radius,center.z,255,100,100,200)
                end
                hints={'[E] 現在地を指定 / [Esc] 戻る'}
                DisableControlAction(0,38,true) DisableControlAction(0,202,true)
                if IsDisabledControlJustPressed(0,202) then showDraft()
                elseif IsDisabledControlJustPressed(0,38) then
                    local key=m.capture
                    m.capture=nil
                    CreateThread(function()
                        local result=call('capture')
                        if manager~=m then return end
                        if result then m.draft[key]=result.point end
                        showDraft()
                    end)
                end

            elseif appearanceId and canCustomize() then
                wait=0
                hints[#hints+1]='[E] 初期キャラ設定を開く / [G] 顔コード'
                DisableControlAction(0,38,true)
                DisableControlAction(0,47,true)
                if IsDisabledControlJustPressed(0,38) then
                    CreateThread(function() openAppearance(appearanceId) end)
                elseif IsDisabledControlJustPressed(0,47) then
                    CreateThread(function() openAppearance(appearanceId,true) end)
                end
            end
        end
        showAreaLabels(areaLabels)
        hint(#hints>0 and table.concat(hints,'  \n') or nil)
        Wait(wait)
    end
end)
local function load()
    loggedOut=false
    local result=call('list')
    if result and not loggedOut then
        managementAdmin=result.admin==true
        if not managementAdmin then visualization=false end
        update(result.points,result.bucket)
    end
end
CreateThread(load)
AddEventHandler('QBCore:Client:OnPlayerLoaded',load)
AddEventHandler('QBCore:Client:OnPlayerUnload',function()
    loggedOut=true
    visualization=false clearVisualization()
    appearanceEditing=false
    if travellingPed then FreezeEntityPosition(travellingPed,false) travellingPed=nil DoScreenFadeIn(0) end
    lib.hideContext(false) lib.closeInputDialog()
    finish() removeTargets()
    points,warnings={},{}
end)
AddEventHandler('onResourceStop',function(resource)
    if resource~=GetCurrentResourceName() then return end
    visualization=false clearVisualization()
    if manager or accessing then lib.hideContext(false) lib.closeInputDialog() end
    if travellingPed then FreezeEntityPosition(travellingPed,false) travellingPed=nil C.teleporting=false end
    finish() removeTargets()
    DoScreenFadeIn(0)
end)

-- 高級エリアだけ、自然発生した歩行者・有人NPC車両を定期的に除去します。
-- 設置NPC、ミッション車、駐車車両、プレイヤー同乗車には触れません。
local function ambient(entity)
    if entity==0 or not DoesEntityExist(entity) or IsEntityAMissionEntity(entity) then return false end
    local population=GetEntityPopulationType(entity)
    return population>=1 and population<=5
end
local function control(entity)
    if not NetworkGetEntityIsNetworked(entity) or NetworkHasControlOfEntity(entity) then return true end
    NetworkRequestControlOfEntity(entity)
    return NetworkHasControlOfEntity(entity)
end
local function inHighArea(entity,areas)
    local c=GetEntityCoords(entity)
    for _,p in ipairs(areas) do
        if (c.x-p.center.x)^2+(c.y-p.center.y)^2<=p.radius^2 then return true end
    end
    return false
end
local function removeAmbient(entity)
    SetEntityAsMissionEntity(entity,true,true)
    DeleteEntity(entity)
end
CreateThread(function()
    while true do
        local areas={}
        if not loggedOut then
            for _,p in pairs(points) do
                if p.kind=='npc_repellent' and p.enabled and p.tier=='high' then areas[#areas+1]=p end
            end
        end
        if #areas>0 then
            local visited={}
            for _,ped in ipairs(GetGamePool('CPed')) do
                if not IsPedAPlayer(ped) and ambient(ped) and inHighArea(ped,areas) then
                    local vehicle=GetVehiclePedIsIn(ped,false)
                    if vehicle==0 then
                        if control(ped) then removeAmbient(ped) end
                    elseif not visited[vehicle] then
                        visited[vehicle]=true
                        if ambient(vehicle) and inHighArea(vehicle,areas) then
                            local occupants={}
                            local safe=true
                            for seat=-1,GetVehicleMaxNumberOfPassengers(vehicle)-1 do
                                local occupant=GetPedInVehicleSeat(vehicle,seat)
                                if occupant~=0 then
                                    if IsPedAPlayer(occupant) or not ambient(occupant) then safe=false break end
                                    occupants[#occupants+1]=occupant
                                end
                            end
                            if safe and #occupants>0 then
                                -- 制御権が揃うまで次回へ回し、乗員だけ消える中途半端な削除を避けます。
                                safe=control(vehicle)
                                for _,occupant in ipairs(occupants) do
                                    if not control(occupant) then safe=false end
                                end
                                if safe then
                                    for _,occupant in ipairs(occupants) do removeAmbient(occupant) end
                                    local empty=true
                                    for _,occupant in ipairs(occupants) do
                                        if DoesEntityExist(occupant) then empty=false break end
                                    end
                                    if empty then removeAmbient(vehicle) end
                                end
                            end
                        end
                    end
                end
            end
        end
        Wait(1000)
    end
end)
