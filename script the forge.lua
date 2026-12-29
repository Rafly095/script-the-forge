-- Eclipse Temple | The Forge
-- Execute at the rocks to start mining immediately. Stop and restart from the panel.
local config = {
    AutoEntry = false,           -- false = mining only. true = enable the lobby and puzzle route.
    AutoSell = false,            -- Optional. Sell non-favorites at Greedy Cey when full.
    EntryDifficulty = "Mythic",  -- Normal, Epic, Legendary, Mythic or Hardcore
    EclipseFirst = true,         -- Clear Moon Stones between Eclipse Rock attempts
    PreviewHealth = 0.50,        -- Stop here without a target, then wait for full regeneration
    AllowSaleInput = true,       -- Normal dialogue / confirmation buttons when no controller method exists
}
local miningOnly = not config.AutoEntry
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Path = game:GetService("PathfindingService")
local Run = game:GetService("RunService")
local Teleport = not miningOnly and game:GetService("TeleportService")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local player = Players.LocalPlayer
if not player or game.GameId ~= 7671049560 then return end
local screen = player:WaitForChild("PlayerGui")
if not miningOnly then
    local loadUntil=os.clock()+100
    repeat
        task.wait(.3)
        local loader=screen:FindFirstChild("LoadingScreen")
        if game:IsLoaded() and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
           and screen:FindFirstChild("Menu") and not (loader and loader.Enabled)
           and workspace:GetAttribute("RaidLoading")~=true then break end
    until os.clock()>=loadUntil
    if workspace:GetAttribute("RaidLoading")==true or (screen:FindFirstChild("LoadingScreen") and screen.LoadingScreen.Enabled) then
        warn("[Eclipse] Still loading. Wait for the game before running again.")
        return
    end
end
local shared = RS:WaitForChild("Shared",30)
local controllers = RS:WaitForChild("Controllers",30)
if not shared or not controllers then return end
local data = shared:WaitForChild("Data")
local ui = controllers:WaitForChild("UIController")
local name = "Eclipse Temple"
local dungeon = not miningOnly and require(data:WaitForChild("Dungeon"))
local place = dungeon and dungeon.HubEntry(name).Config.PlaceIDs[game.GameId]
local tierNames = {"Normal","Epic","Legendary","Mythic","Hardcore"}
local function tierId(value)
    local id=tonumber(value)
    if id and tierNames[id] then return id end
    if type(value)=="string" then
        for i,label in ipairs(tierNames) do
            if label:lower()==value:lower() then return i end
        end
    end
end
-- The lobby setting only controls a new solo queue. Inside, read the live tier."Ewalkerite","Fireatacckite","Aidaite"
local entryTier=tierId(config.EntryDifficulty) or 4
local pc = require(controllers:WaitForChild("PlayerController"))
local invOK,inv = pcall(require,ui:WaitForChild("Inventory",20))
if not invOK then inv=nil end
local oreNames = {}
for _, item in pairs(require(data:WaitForChild("Ore"))) do
    if type(item)=="table" and item.Name then oreNames[item.Name]=item end
end
local targetNames = {"eclipse_stone"}
local targetOres = {}
for _,id in ipairs(targetNames) do targetOres[id]=true end

local env = (getgenv and getgenv()) or _G
local key = "EclipseTempleHelper"
local ticketKey = key .. tostring(player.UserId)
local previous = env[key]
local lastCheckpoint = not miningOnly and previous and previous.checkpoint
if previous and previous.destroy then previous.destroy(true) end
local app = {miningOnly=miningOnly, on=false, epoch=0, note="Ready", links={}, checkpoint=lastCheckpoint, sold=0, missed={}, resting=setmetatable({},{__mode="k"}), retryAt=0}
env[key] = app
local flat = Vector3.new(1,0,1)
local up = Vector3.yAxis
local function horizontal(a,b) return ((a-b)*flat).Magnitude end
local function position(x)
    if x:IsA("Attachment") then return x.WorldPosition end
    if x:IsA("PVInstance") then return x:GetPivot().Position end
    return x:FindFirstAncestorWhichIsA("BasePart").Position
end
local function rig()
    local c = player.Character
    local r = c and c:FindFirstChild("HumanoidRootPart")
    local h = c and c:FindFirstChildOfClass("Humanoid")
    if h and r and h.Health>0 then return r,h,c end
end
local function world()
    return workspace:GetAttribute("DungeonRun"),tierId(workspace:GetAttribute("DungeonTier")),tonumber(workspace:GetAttribute("DungeonStep"))
end
local function level()
    local levels=workspace:FindFirstChild("RaidLevels")
    return levels and (levels:FindFirstChild("1") or levels:FindFirstChildWhichIsA("Model"))
end
local function rocks()
    local beds=workspace:FindFirstChild("Rocks")
    local area=beds and beds:FindFirstChild(name)
    local out,ec,mc={},0,0
    local root=miningOnly and rig()
    if not area or (miningOnly and not root) then return out,ec,mc end
    -- Some beds have nested models. Only walk to local rocks, never across
    -- the dungeon to rocks that were already replicated at the entrance.
    for _,v in ipairs(area:GetDescendants()) do
        if (v.Name=="Eclipse Rock" or v.Name=="Moon Stone") and v:IsA("Model") and (v:GetAttribute("Health") or 0)>0 then
            local box=v:FindFirstChild("Hitbox")
            if box and (not root or (box.Position-root.Position).Magnitude<=300) then
                if v.Name=="Eclipse Rock" then ec+=1 else mc+=1 end
                table.insert(out,v)
            end
        end
    end
    return out,ec,mc
end
-- The game creates all the rocks before the first puzzle. A rock in the
-- distance is not evidence of a carry. Check the character's actual position.
local function nearMine(list)
    local r=rig()
    if not r then return false end
    for _,rock in ipairs(list) do
        local box=rock:FindFirstChild("Hitbox")
        if box and math.abs(r.Position.Y-box.Position.Y)<=18 and horizontal(r.Position,box.Position)<=75 then
            return true
        end
    end
    return false
end
-- Remember the furthest step for this instance, including while paused.
-- Only the UI and route dispatcher scan for nearby rocks, never the per-frame move checks.
local function routeStage(scan,list)
    local n,t,s=world()
    if game.PlaceId~=place or n~=name or not t then return nil,t end
    local rewards=screen:FindFirstChild("RaidRewards")
    if rewards and rewards.Enabled then
        app.checkpoint=nil
        return nil,t
    end
    local lv=level()
    local checkpoint=app.checkpoint
    if not checkpoint or checkpoint.job~=game.JobId or checkpoint.tier~=t
       or (lv and checkpoint.level and lv~=checkpoint.level) then
        checkpoint={job=game.JobId,level=lv,tier=t,step=0}
        app.checkpoint=checkpoint
    end
    if lv then checkpoint.level=lv end
    if not s or s<1 or s%1~=0 then return nil,t end
    if scan and s<9 and checkpoint.step<9 and nearMine(list or rocks()) then s=9 end
    checkpoint.step=math.max(checkpoint.step,s)
    -- Step 9 is the mining area. Never downgrade it to an earlier puzzle.
    -- Before the mine, wait out a stale step instead of replaying it.
    return checkpoint.step,t,s<checkpoint.step and checkpoint.step<9
end
local function valid(token,step)
    if env[key]~=app or not app.on or token~=app.epoch then return false end
    if not step then return true end
    if miningOnly then return step=="mine" and rig()~=nil end
    local current,t,stale=routeStage(false)
    if current~=step or stale or (app.runTier and t~=app.runTier) or not rig() then return false end
    if step==9 then return not workspace:GetAttribute("DungeonClean") end
    return step<9 and not app.waitMine and #Players:GetPlayers()==1
end
local function say(s) app.note=s end
local function stopMoving()
    local r,h=rig()
    if h then h:MoveTo(r.Position) h:Move(Vector3.zero,false) end
    if app.prompt then pcall(function() app.prompt:InputHoldEnd() end) app.prompt=nil end
    if app.tool then pcall(function() app.tool:Deactivate() end) app.tool=nil end
end
local function waitFor(token,step,seconds,predicate)
    local deadline=os.clock()+seconds
    repeat
        if not valid(token,step) then return false end
        if predicate() then return true end
        task.wait(.055)
    until os.clock()>=deadline
    return valid(token,step) and predicate() or false
end
local function stall(token,step,seconds)
    local untilTime=os.clock()+seconds
    return waitFor(token,step,seconds+.1,function() return os.clock()>=untilTime end)
end
local function raycast(point,top,depth,exclude)
    local filter=RaycastParams.new()
    filter.FilterType=Enum.RaycastFilterType.Exclude
    filter.RespectCanCollide=true
    local lv=not miningOnly and level()
    local skips={}
    local function skip(v) if v then table.insert(skips,v) end end
    skip(workspace:FindFirstChild("Living")) skip(player.Character) skip(workspace:FindFirstChild("Debris"))
    skip(lv and lv:FindFirstChild("Markers")) skip(exclude)
    filter.FilterDescendantsInstances=skips
    local hit=workspace:Raycast(point*flat+up*top,-up*depth,filter)
    return hit and hit.Position
end
local function ground(point,height,depth,exclude)
    local floor=raycast(point,height,depth or 48,exclude)
    if floor then return floor+up*2.8 end
end
local function move(token,step,target,tolerance,timeout,jump)
    if not valid(token,step) then return false end
    local r,h=rig()
    if not r then return false end
    local function reached()
        return horizontal(r.Position,target)<tolerance and math.abs(r.Position.Y-target.Y)<6
    end
    if reached() then return true end
    local deadline=os.clock()+timeout
    local best=math.huge
    local lastProgress=os.clock()
    local lastOrder=0
    local triedJump=false
    if jump then h.Jump=true end
    repeat
        if not valid(token,step) or not r.Parent or h.Health<=0 then break end
        if step==4 and app.pullToken==token then return false end
        if reached() then h:Move(Vector3.zero,false) return true end
        local now=os.clock()
        local remaining=horizontal(r.Position,target)
        if remaining<best-.45 then lastProgress=now best=remaining end
        if now-lastOrder>.65 then h:MoveTo(target) lastOrder=now end
        if now-lastProgress>.65 and not triedJump and remaining>.2 then
            triedJump=true
            h.Jump=true
            local dir=((target-r.Position)*flat).Unit
            repeat
                Run.RenderStepped:Wait()
                if not valid(token,step) or (step==4 and app.pullToken==token) then return false end
                h:Move(dir,false)
            until os.clock()-now>.62 or reached() or (target-r.Position):Dot(dir)<1
            h:Move(Vector3.zero,false)
            lastOrder=0
        end
        if now-lastProgress>1.95 then break end
        task.wait(.055)
    until os.clock()>deadline
    if r.Parent and app.epoch==token then h:Move(Vector3.zero,false) h:MoveTo(r.Position) end
    return false
end
local function navigate(token,step,target,tolerance,tries)
    tolerance=tolerance or 3
    if not target then return false end
    for attempt=1,(tries or 3) do
        if not valid(token,step) then return false end
        local r,h=rig()
        if horizontal(r.Position,target)<tolerance and math.abs(r.Position.Y-target.Y)<6 then return true end
        if horizontal(r.Position,target)<18 and math.abs(r.Position.Y-target.Y)<7 and attempt==1 then
            if move(token,step,target,tolerance,3) then return true end
        end
        if not valid(token,step) then return false end
        local path=Path:CreatePath({AgentRadius=2,AgentHeight=5,AgentCanJump=true,WaypointSpacing=10})
        local ok=pcall(path.ComputeAsync,path,r.Position,target)
        local points=ok and path.Status==Enum.PathStatus.Success and path:GetWaypoints()
        path:Destroy()
        if not valid(token,step) then return false end
        if points and #points>0 then
            for i=2,#points do
                local wp=points[i]
                local dist=horizontal(r.Position,wp.Position)
                local tol=i==#points and tolerance or 2.25
                if not move(token,step,wp.Position+up*2.6,tol,2.3+dist/math.max(h.WalkSpeed,6),wp.Action==Enum.PathWaypointAction.Jump) then break end
            end
        end
        if not valid(token,step) then return false end
        if horizontal(r.Position,target)<tolerance+.6 and math.abs(r.Position.Y-target.Y)<7 then
            h:MoveTo(r.Position)
            return true
        end
        task.wait(.18)
    end
    return false
end
local function viewTarget(r,pt)
    local cam=workspace.CurrentCamera
    if not cam or cam.CameraType~=Enum.CameraType.Custom then return false end
    local _,visible=cam:WorldToViewportPoint(pt)
    if visible or (pt-r.Position).Magnitude<.2 then return false end
    cam.CFrame=CFrame.lookAt(r.Position+up*6-(pt-r.Position).Unit*8,pt)
    return true
end
local function hold(token,step,pr,seconds)
    if not pr or not pr.Parent or not pr.Enabled or not valid(token,step) then return false end
    local r=rig()
    if (r.Position-position(pr.Parent)).Magnitude>pr.MaxActivationDistance then return false end
    if viewTarget(r,position(pr.Parent)) and not stall(token,step,.25) then return false end
    if not pr.Parent or not pr.Enabled or (r.Position-position(pr.Parent)).Magnitude>pr.MaxActivationDistance then return false end
    app.prompt=pr
    pr:InputHoldBegin()
    local limit=os.clock()+(seconds or pr.HoldDuration)+.18
    repeat task.wait(.05) until os.clock()>=limit or not valid(token,step) or not pr.Parent or not pr.Enabled
    if app.prompt==pr then
        app.prompt=nil
        pcall(function() pr:InputHoldEnd() end)
    end
    return valid(token,step)
end
local function counter()
    local replica=pc.Replica and pc.Replica.Data
    local bag=replica and replica.Inventory
    if not bag or type(bag.Misc)~="table" then return end
    local oreCount,runes,targets=0,0,0
    for k,v in pairs(bag) do
        if oreNames[k] and type(v)=="number" and v>0 then
            oreCount+=v
            if targetOres[k] then targets+=v end
        end
    end
    for _,item in pairs(bag.Misc) do
        if type(item)=="table" and item.GUID and item.Id and item.Traits then runes+=1 end
    end
    if not inv then
        local module=ui:FindFirstChild("Inventory")
        if not module then return end
        local ready,controller=pcall(require,module)
        if not ready or not controller then return end
        inv=controller
    end
    local ok,cap=pcall(inv.GetBagCapacity,inv)
    if not ok or type(cap)~="number" or cap<1 then return end
    return {used=oreCount+runes,capacity=cap,targets=targets,bag=bag,favorites=replica.Favorites}
end
local function prompts(where)
    local t={}
    if where then
        for _,v in ipairs(where:GetDescendants()) do
            if v:IsA("ProximityPrompt") and v.Enabled then table.insert(t,v) end
        end
    end
    return t
end

local function mark(armed)
    local v=armed and (tostring(os.time()).."/"..(config.AutoSell and "1" or "0").."/"..(config.EclipseFirst and "1" or "0")) or ""
    return pcall(Teleport.SetTeleportSetting,Teleport,ticketKey,v)
end
local function resume()
    if game.PlaceId~=place then return false end
    local ok,s=pcall(Teleport.GetTeleportSetting,Teleport,ticketKey)
    if not ok or type(s)~="string" then return false end
    local ts,sell,priority=s:match("^(%d+)/(%d)/(%d)$")
    if not ts then return false end
    mark(false)
    local elapsed=os.time()-tonumber(ts)
    if elapsed<0 or elapsed>240 then return false end
    config.AutoSell=sell=="1"
    config.EclipseFirst=priority=="1"
    return true
end
local function enter(token)
    if not config.AutoEntry then return false,"Enter Eclipse Temple to continue" end
    if workspace:GetAttribute("DungeonRun") or workspace:GetAttribute("RaidLoadType") then return false,"Already in another activity" end
    local matchmaking=require(ui:WaitForChild("Matchmaking"))
    local difficulty=entryTier
    local tier=dungeon.GetTier(name,difficulty)
    if not tier or tierId(tier.Name)~=difficulty or not place then return false,"Check the dungeon settings" end
    local queueName=tierNames[difficulty].." Solo"
    if not valid(token) then return false end
    if matchmaking:IsSearching() or matchmaking.State.Mode~="Idle" then return false,"Matchmaking already active" end
    say("Joining "..queueName)
    mark(true)
    app.search=matchmaking
    local ok=pcall(matchmaking.Search,matchmaking,name,difficulty,1,0)
    if ok then
        local started=os.clock()
        while valid(token) and os.clock()-started<55 do
            local s=matchmaking.State
            if s.Activity==name and tierId(s.Tier)==difficulty and s.Squad==1 then
                say(s.Mode=="Launching" and "Entering Eclipse Temple" or "Waiting for "..queueName)
            elseif s.Mode~="Idle" and s.Activity then break
            elseif os.clock()-started>6 then break end
            task.wait(.25)
        end
    end
    if valid(token) then mark(false) end
    return false,"Entry stopped. Check matchmaking."
end
local function approach(token,step,marker,height)
    local lv=level()
    local m=lv and lv.Markers:FindFirstChild(marker)
    if not m then return false end
    local landing=ground(m.Position,height or 310,42)
    if not landing then return false end
    return navigate(token,step,landing,2.8)
end

local function activate(tool)
    local tc=controllers:FindFirstChild("ToolController")
    if tc then
        local ok=pcall(function()
            local controller=require(tc)
            -- Pickaxe swings use the equipped tool alone. The extra weapon
            -- argument returns normally but never starts the mining action.
            if tool.Name=="Pickaxe" then
                controller:ToolActivated(tool)
            else
                controller:ToolActivated(tool,true)
            end
        end)
        if ok then return true end
    end
    tool:Activate()
    return false
end
local function useTool(token,step,slot,guard)
    if not valid(token,step) then return false end
    local r,h,c=rig()
    local tool=c:FindFirstChild(slot)
    if not tool then
        local bag=player:FindFirstChildOfClass("Backpack")
        tool=bag and bag:FindFirstChild(slot)
        if not tool or not tool:IsA("Tool") then return false end
        h:EquipTool(tool)
        if not waitFor(token,step,1.2,function() return tool.Parent==c end) then return false end
        if not stall(token,step,.26) then return false end
    end
    if tool.Enabled and valid(token,step) and tool.Parent==c then
        if guard and not guard() then return false end
        app.tool=tool
        local byController=activate(tool)
        stall(token,step,.19)
        if not byController then tool:Deactivate() end
        app.tool=nil
        return true
    end
    return false
end
local function nearestMob()
    local folder=workspace:FindFirstChild("Living")
    local r=rig()
    local target,dist=nil,math.huge
    if r and folder then
        for _,m in ipairs(folder:GetChildren()) do
            if m:IsA("Model") and m:GetAttribute("RaidMob")==true and not Players:GetPlayerFromCharacter(m) then
                local h=m:FindFirstChildOfClass("Humanoid")
                local p=m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
                if h and h.Health>0 and p then
                    local d=(p.Position-r.Position).Magnitude
                    if d<dist then target=p dist=d end
                end
            end
        end
    end
    return target,dist
end
local function face(token,step,where,seconds)
    local r,h=rig()
    if not r then return end
    local endAt=os.clock()+(seconds or .095)
    repeat
        Run.RenderStepped:Wait()
        if not valid(token,step) then return end
        local vec=(where-r.Position)*flat
        if vec.Magnitude<.5 then break end
        h:Move(vec.Unit,false)
    until os.clock()>=endAt
    h:Move(Vector3.zero,false)
end
-- While charging, keep away from the edge. During cleanup the last ranged
-- enemy can stand beyond that radius. Leave room for a swing and knockback.
local function sanctumBand(cleaning)
    if cleaning then return 81,72 end
    return 58,51
end
local function sanctumAim(center,enemy)
    local delta=(enemy-center)*flat
    local radius=delta.Magnitude
    if radius<=58 then return enemy,5 end
    local limit=sanctumBand(true)
    local radiusGoal=math.min(radius-4,limit-5)
    if radius-radiusGoal>7 then return end
    local p=center+delta.Unit*radiusGoal
    local top=enemy.Y+6
    local at=ground(p,top,17)
    local beyond=ground(p+delta.Unit*9,top,17)
    if not at or not beyond or math.abs(at.Y-enemy.Y)>4 or math.abs(at.Y-beyond.Y)>4 then return end
    return at,1.6
end
local function cleanup(token,step)
    say("Clearing remaining enemies")
    local target,dist=nearestMob()
    if step==4 and app.pullToken==token then
        task.wait(.12)
        return true
    end
    if target then
        if dist>8 then
            local aim,tolerance=target.Position,5
            if step==4 then
                local center=level().Markers.Pillars.Position
                aim,tolerance=sanctumAim(center,target.Position)
                if not aim or (app.lureTarget==target and horizontal(target.Position,center)>72) then
                    -- Finish drawing a ranged enemy inward before chasing again.
                    app.lureTarget=target
                    say("Drawing enemy toward center")
                    local dir=((target.Position-center)*flat).Unit
                    aim=ground(center+dir*32,target.Position.Y+8,22)
                    tolerance=4
                else
                    app.lureTarget=nil
                end
            end
            if aim then navigate(token,step,aim,tolerance,1) end
        elseif not app.tool then
            face(token,step,target.Position)
            useTool(token,step,"Weapon")
        end
    end
    task.wait(.18)
    return true
end
local function defend(token)
    while valid(token) and not app.waitMine do
        local _,_,step=world()
        if (step==2 or step==4 or step==8) and valid(token,step) and not app.tool
           and not app.prompt and not workspace:GetAttribute("DungeonClean") then
            local target,distance=nearestMob()
            if target and distance<10 then pcall(useTool,token,step,"Weapon") end
        end
        task.wait(.32)
    end
end

local function sanctumGuard(token)
    local center=level().Markers.Pillars.Position
    local pulling=false
    while valid(token,4) do
        local r,h=rig()
        local delta=(center-r.Position)*flat
        local limit,release=sanctumBand(workspace:GetAttribute("DungeonClean"))
        if delta.Magnitude>limit then
            pulling=true
            app.pullToken=token
        end
        if pulling then
            if delta.Magnitude<=release then
                h:Move(Vector3.zero,false)
                pulling=false
                app.pullToken=nil
            else
                h:Move(delta.Unit,false)
            end
        end
        Run.RenderStepped:Wait()
    end
    if app.pullToken==token then app.pullToken=nil end
end

local function chooseLion(lv,origin)
    local pieces,goals={},{}
    local puzzle=lv:FindFirstChild("DungeonPuzzle")
    if not puzzle then return end
    for _,v in ipairs(puzzle:GetChildren()) do
        if v.Name=="LionTile" and v:IsA("BasePart") then table.insert(goals,v) end
    end
    local all={}
    for _,pr in ipairs(lv.Map:GetDescendants()) do
        if pr.Name=="DungeonLion" and pr:IsA("ProximityPrompt") then
            local b=pr:FindFirstAncestorWhichIsA("BasePart")
            local model=b and b:FindFirstAncestorOfClass("Model")
            if b and model then
                table.insert(all,b)
                if pr.Enabled then
                    local turn=pr.ActionText=="Turn"
                    local dir=model:GetAttribute("DungeonGuide")
                    if turn or typeof(dir)=="Vector3" then
                        table.insert(pieces,{b=b,model=model,pr=pr,turn=turn,guide=dir})
                    end
                end
            end
        end
    end
    if #pieces==0 or #goals==0 then return end
    local axes={goals[1].CFrame.RightVector,-goals[1].CFrame.LookVector}
    local cell=dungeon.HubEntry(name).Puzzle.Cell
    local function gap(v)
        return math.max(math.abs(v:Dot(axes[1])),math.abs(v:Dot(axes[2])))
    end
    local free={}
    for _,tile in ipairs(goals) do
        local occupied=false
        for _,b in ipairs(all) do if gap(b.Position-tile.Position)<cell*.5 then occupied=true break end end
        if not occupied then table.insert(free,tile) end
    end
    local best,weight
    for _,piece in ipairs(pieces) do
        local b=piece.b
        if piece.turn then return piece end
        local misses=app.missed[b] or 0
        for _,axis in ipairs(axes) do
            for _,sign in ipairs({1,-1}) do
                local push=axis*sign
                local landing=b.Position+push*cell
                local from=b.Position-push*16
                local clear=true
                for _,other in ipairs(all) do
                    if b~=other and (gap(landing-other.Position)<cell*1.88 or gap(from-other.Position)<cell*1.12) then clear=false break end
                end
                if clear then
                    local along=piece.guide:Dot(push)>.9
                    for _,tile in ipairs(free) do
                        local v=tile.Position-b.Position
                        local distance=math.abs(v:Dot(axes[1]))+math.abs(v:Dot(axes[2]))
                        local toward=v:Dot(push)>cell*.48
                        local score=horizontal(origin,from)*.4+distance+misses*115
                        if along then score-=65 end
                        if not toward then score+=230 end
                        if gap(landing-tile.Position)<cell*.5 then score-=240 end
                        if piece.b==app.lastLion and misses==0 then score-=70 end
                        if app.lastDirection and piece.b==app.lastLion and push:Dot(app.lastDirection)<-.8 then score+=170 end
                        if not weight or score<weight then
                            best=table.clone(piece)
                            best.dir=push
                            weight=score
                        end
                    end
                end
            end
        end
    end
    return best
end
local function lions(token)
    local r,h=rig()
    local lv=level()
    local chosen=chooseLion(lv,r.Position)
    if not chosen then say("Waiting for lion markers") task.wait(.4) return false end
    local b,pr=chosen.b,chosen.pr
    local start=b.Position
    local floorY=pr.Parent.WorldPosition.Y-3.5
    local progress=workspace:GetAttribute("DungeonProgress") or 0
    local action=chosen.turn and "Turning" or "Pushing"
    say(action.." lion  ·  "..progress.." / "..tostring(workspace:GetAttribute("DungeonGoal") or 4))
    local success=false
    if chosen.turn then
        local away=((r.Position-start)*flat).Unit
        if (r.Position-position(pr.Parent)).Magnitude>pr.MaxActivationDistance then
            navigate(token,2,start*flat+up*floorY+away*12.8,1.7,2)
        end
        local look=chosen.model:GetPivot().LookVector
        if pr.ActionText=="Turn" and hold(token,2,pr) then
            success=waitFor(token,2,1,function()
                return not pr.Parent or not pr.Enabled or pr.ActionText~="Turn" or workspace:GetAttribute("DungeonProgress")~=progress
                    or chosen.model:GetPivot().LookVector:Dot(look)<.96
            end)
        end
    else
        local push=(chosen.dir*flat).Unit
        local behind=start*flat+up*floorY-push*16
        if navigate(token,2,behind,1.55,3) and valid(token,2) and pr.Enabled and pr.ActionText~="Turn"
           and (b.Position-start).Magnitude<1 and chosen.model:GetAttribute("DungeonGuide")==chosen.guide then
            local untilTime=os.clock()+2.5
            repeat
                Run.RenderStepped:Wait()
                if not valid(token,2) or not b.Parent then break end
                h:Move(push,false)
            until (b.Position-start).Magnitude>.7 or os.clock()>=untilTime or pr.ActionText=="Turn"
            if app.epoch==token then h:Move(Vector3.zero,false) end
            success=waitFor(token,2,.6,function() return not b.Parent or (b.Position-start).Magnitude>1 or pr.ActionText=="Turn" end)
        end
    end
    if success then app.lastLion=b app.lastDirection=chosen.dir end
    app.missed[b]=success and 0 or (app.missed[b] or 0)+1
    if valid(token,2) then stall(token,2,success and .55 or .3) end
    return success
end

local function startBridge(token)
    local trigger=dungeon.HubEntry(name).Rises[1].Trigger
    return approach(token,3,trigger,307)
end
-- Only the upper deck counts. The narrow supports under the slabs also
-- collide, so a deep ray or a path to the far ledge can accept the underside.
local function bridgeFloor(point)
    return ground(point,300,20)
end
local function bridgeReady(across)
    local function raised(x,z,minY)
        local v=bridgeFloor(Vector3.new(x,0,z))
        return v and v.Y>=minY
    end
    return (across or (raised(-10674,356,286) and raised(-10703,356,288.5)))
        and raised(-10724,362,287.5) and raised(-10746,362,284.8)
end
-- Check both shoulders on the approach and the last few studs of the
-- landing. Only a planned jump may cross an unsupported section.
local function bridgeLane(origin,destination,jumpX)
    local delta=(destination-origin)*flat
    local distance=delta.Magnitude
    if distance<.1 then return true end
    local dir=delta.Unit
    local side=dir:Cross(up)*1.5
    local runway=distance
    if jumpX then
        if dir.X>-.97 then return false end
        runway=(jumpX-origin.X)/dir.X
        if runway<6 or runway>distance-6 then return false end
    end
    local function supported(point)
        return bridgeFloor(point) and bridgeFloor(point+side) and bridgeFloor(point-side)
    end
    for i=1,math.ceil(runway) do
        if not supported(origin+dir*math.min(i,runway)) then return false end
    end
    if jumpX then
        for i=0,4 do
            if not supported(destination-dir*i) then return false end
        end
    end
    return true
end
local function bridgeLeg(token,x,z,jumpX)
    if not valid(token,3) then return false end
    local r,h=rig()
    local origin=r.Position
    local target=bridgeFloor(Vector3.new(x,0,z))
    if origin.Y<280 then return false,"Below bridge  ·  Route paused" end
    if not target or not bridgeLane(origin,target,jumpX) then
        return false,"Bridge path is not clear"
    end
    local started=os.clock()
    local timeout=1.5+horizontal(origin,target)/10
    local launch,airborne,arrived=nil,false,false
    local reason="Bridge crossing paused"
    repeat
        Run.RenderStepped:Wait()
        if not valid(token,3) or not r.Parent then break end
        if r.Position.Y<280 then reason="Below bridge  ·  Route paused" break end
        local remaining=(target-r.Position)*flat
        local grounded=h.FloorMaterial~=Enum.Material.Air
        -- A jump request can be ignored. Do not keep running off the edge.
        if launch and not airborne then
            if not grounded or r.Position.Y>launch.Y+.3 then
                airborne=true
            elseif launch.X-r.Position.X>.7 then
                reason="Jump missed  ·  Route paused"
                break
            end
        end
        if remaining.Magnitude<1.6 and grounded then
            arrived=math.abs(r.Position.Y-target.Y)<2.5 and (not jumpX or airborne)
            break
        end
        if jumpX and not launch then
            if r.Position.X<=jumpX+2 and h.WalkSpeed<20 then
                reason="Enable AutoRun for the bridge"
                break
            end
            if r.Position.X<=jumpX then
                if not grounded or math.abs(r.Position.Z-z)>2 then break end
                h.Jump=true
                launch=r.Position
            end
        end
        h:Move(remaining.Magnitude>.5 and remaining.Unit or Vector3.zero,false)
    until os.clock()-started>timeout
    if token==app.epoch and r.Parent then h:Move(Vector3.zero,false) end
    if not arrived then return false,reason end
    return true
end
local function risingBridge(token)
    local r=rig()
    if r.Position.Y<280 then return false,"Below bridge  ·  Route paused" end
    -- A restart on the higher slab must not walk back across the seam.
    local deck=bridgeFloor(r.Position)
    local across=r.Position.X<=-10688 and deck and deck.Y>=287.8
    say("Waiting for the rising pillars")
    if not waitFor(token,3,10,function() return bridgeReady(across) end)
       or not stall(token,3,.3) or not bridgeReady(across) then
        return false,"Bridge has not risen"
    end
    say("Crossing the rising pillars")
    if not across then
        -- The seam opens near Z=363..367. Stay at Z=356 and jump
        -- before the floor dips, while the character is still grounded.
        local ok,why=bridgeLeg(token,-10674,356)
        if not ok then return false,why end
        ok,why=bridgeLeg(token,-10703,356,-10685.5)
        if not ok then return false,why end
    end
    local ok,why=bridgeLeg(token,-10712,362)
    if not ok then return false,why end
    return bridgeLeg(token,-10746,362,-10725.5)
end
local function sanctum(token)
    local r=rig()
    if r.Position.Y<280 then return false,"Below bridge  ·  Route paused" end
    if r.Position.X>-10609 then
        say("Crossing the Sun Gate")
        if not startBridge(token) then return false end
    end
    if r.Position.X>-10733 then
        local ok,why=risingBridge(token)
        if not ok then return false,why end
    end
    say("Entering the Floating Sanctum")
    return approach(token,3,"Goal_Sanctum")
end
local function comeClose(token,step,pr)
    local r=rig()
    local pt=position(pr.Parent)
    local max=pr.MaxActivationDistance
    local function near() return (r.Position-pt).Magnitude<max-.25 end
    if near() then return true end
    local delta=(r.Position-pt)*flat
    local dir=delta.Magnitude>0 and delta.Unit or Vector3.xAxis
    for _,angle in ipairs({0,1.15,-1.15,math.pi}) do
        if not valid(token,step) or not pr.Parent or not pr.Enabled then return false end
        local target=pt+CFrame.Angles(0,angle,0):VectorToWorldSpace(dir)*(max*.68)
        local g=ground(target,pt.Y+6,30)
        if g and math.abs(g.Y-pt.Y)<max*.72 then
            navigate(token,step,g,2.4,1)
            if near() then return true end
        end
    end
    return false
end
local function charge(token)
    local _,_,step=world()
    local target=workspace:GetAttribute("DungeonTarget")
    local progress=workspace:GetAttribute("DungeonProgress") or 0
    local goal=workspace:GetAttribute("DungeonGoal")
    local pr,least
    local r=rig()
    for _,v in ipairs(prompts(level())) do
        if (step==4 and v.Name=="DungeonPillar" and v.ActionText=="Charge")
            or (step==5 and v.ActionText=="Awaken")
            or (step==8 and v.ActionText=="Awaken") then
            local pt=position(v.Parent)
            local s=horizontal(target or r.Position,pt)
            if not least or s<least then least=s pr=v end
        end
    end
    if not pr or (step==8 and target and least>28) then task.wait(.4) return false end
    local label=step==8 and "Gallery statue" or step==5 and "Central pillar" or "Pillar charge"
    say(label..(goal and ("  ·  "..progress.." / "..goal) or ""))
    if step==4 then
        local pt=position(pr.Parent)
        local center=level().Markers.Pillars.Position
        local dir=((center-pt)*flat).Unit
        if horizontal(r.Position,center)>48 or (r.Position-pt).Magnitude>pr.MaxActivationDistance-1 then
            local safe=ground(pt+dir*12,pt.Y+5,25)
            if not safe then return false end
            navigate(token,step,safe,2.65,2)
        end
        if not valid(token,step) or not pr.Parent or (r.Position-pt).Magnitude>pr.MaxActivationDistance then return false end
        local mob,distance=nearestMob()
        if mob and distance<10 and not app.tool then
            useTool(token,step,"Weapon")
            if not valid(token,step) then return false end
        end
    elseif not comeClose(token,step,pr) then return false end
    if not valid(token,step) or workspace:GetAttribute("DungeonTarget")~=target then return true end
    if not hold(token,step,pr) then return false end
    local moved=waitFor(token,step,2,function()
        return (workspace:GetAttribute("DungeonProgress") or 0)~=progress or workspace:GetAttribute("DungeonClean")
          or not pr.Parent or not pr.Enabled or workspace:GetAttribute("DungeonTarget")~=target
    end)
    stall(token,step,.35)
    return moved
end

local function greet(token,step)
    local folder=workspace:FindFirstChild("Proximity")
    local npc=folder and folder:FindFirstChild("Greedy Cey")
    local prompt=npc and npc:FindFirstChildWhichIsA("ProximityPrompt",true)
    if not prompt or not prompt.Enabled then return false,"Greedy Cey is unavailable" end
    say("Walking to Greedy Cey")
    if not comeClose(token,step,prompt) then return false,"Cannot reach Greedy Cey" end
    if not stall(token,step,.45) then return false end
    if not hold(token,step,prompt) then return false,"Seller prompt unavailable" end
    return true
end

local function shown(obj)
    if not obj or not obj:IsDescendantOf(screen) then return false end
    while obj and obj~=screen do
        if obj:IsA("LayerCollector") and not obj.Enabled then return false end
        if obj:IsA("GuiObject") and not obj.Visible then return false end
        obj=obj.Parent
    end
    return true
end
-- The built-in MiscSell controller owns the basket. Only its dialogue and
-- final on-screen buttons need ordinary input, with a hit test at each click.
local function click(token,step,b,guard)
    if not config.AllowSaleInput or not valid(token,step) or not config.AutoSell then return false end
    if not b or not b:IsA("GuiButton") or not b.Active or not b.Interactable or not shown(b) then return false end
    if b.AbsoluteSize.X<4 or b.AbsoluteSize.Y<4 or Input:GetFocusedTextBox() then return false end
    local function onTop()
        local xy=b.AbsolutePosition+b.AbsoluteSize/2
        for _,item in ipairs(screen:GetGuiObjectsAtPosition(xy.X,xy.Y)) do
            if item:IsA("GuiButton") and item.Active then
                if item==b then return xy+GuiService:GetGuiInset() end
                break
            end
        end
    end
    local point=onTop()
    if not point then return false end
    local ok,result=pcall(function()
        local vi=game:GetService("VirtualInputManager")
        vi:SendMouseMoveEvent(point.X,point.Y,game)
        task.wait(.09)
        local actual=onTop()
        if not actual or (actual-point).Magnitude>1 or not valid(token,step) or not config.AutoSell or not guard() then return false end
        vi:SendMouseButtonEvent(point.X,point.Y,0,true,game,0)
        task.wait(.055)
        local still=onTop()
        local safe=still and (still-point).Magnitude<=1 and valid(token,step) and config.AutoSell and guard()
        if not safe then vi:SendMouseMoveEvent(1,1,game) end
        vi:SendMouseButtonEvent(safe and point.X or 1,safe and point.Y or 1,0,false,game,0)
        return safe
    end)
    return ok and result
end
local function sellList(ms,st)
    if not st or st.used<st.capacity or type(st.favorites)~="table" or not inv then return end
    if not ms.IsOpen or ms.Filter.Type~="Ore" or ms.Filter.Query~="" then return end
    local map={}
    local n,total=0,0
    for _,item in pairs(ms:MatchingSellable()) do
        local id=item.Id
        if item.Kind~="Ore" or type(id)~="string" or not oreNames[id] or id~=item.Name or item.Favorite~=false
           or type(item.Count)~="number" or item.Count<=0 or item.Count~=st.bag[id] or map[id]
           or st.favorites[id] or inv:IsItemFavorited(id) or oreNames[id].NotSellable then return end
        if not targetOres[id] and id~="Eclipse Stone" then
            map[id]=item.Count
            total+=item.Count
            n+=1
        end
    end
    return map,n,total
end
local function sameAmounts(a,b)
    if not a or not b then return false end
    for k,v in pairs(a) do if b[k]~=v then return false end end
    for k,v in pairs(b) do if a[k]~=v then return false end end
    return true
end

local function sellFull(token,step)
    if not config.AutoSell then return false,"Stash full  ·  Auto Sell off" end
    local info=counter()
    if not info or info.used<info.capacity then return false,"Stash changed, sale paused" end
    if type(info.favorites)~="table" then return false,"Favorites not available" end
    local ms=require(ui.MiscSell)
    local dialog=screen:FindFirstChild("DialogueUI")
    local sellGui=screen:FindFirstChild("Sell")
    if not dialog or not sellGui or ms.IsOpen or dialog.Enabled or next(ms.Basket) then return false,"Close the current menu first" end
    local function allowed()
        local s=counter()
        return config.AutoSell and s and s.used>=s.capacity and valid(token,step)
    end
    local greeted,msg=greet(token,step)
    if not greeted then return false,msg end
    if not waitFor(token,step,3,function() return dialog.Enabled or ms.IsOpen end) then
        if not allowed() then return false,"Sale stopped" end
        greeted,msg=greet(token,step)
        if not greeted then return false,msg end
    end
    local yes
    local function sellerReply()
        if ms.IsOpen then return true end
        if not dialog.Enabled or not dialog.PromptFrame.TextLabel.Text:lower():find("sell your items",1,true) then return false end
        for _,row in ipairs(dialog.ResponseBillboard.List:GetChildren()) do
            local b=row:FindFirstChild("Button")
            if b and b:IsA("TextButton") and b.Text=='["Yes."]' and shown(b) and b.AbsoluteSize.Y>0 then yes=b return true end
        end
        return false
    end
    if not waitFor(token,step,7,sellerReply) then return false,"Check Greedy Cey's dialogue" end
    if not ms.IsOpen then
        stall(token,step,.38)
        if not click(token,step,yes,function() return allowed() and dialog.Enabled and sellerReply() end) then
            return false,"Cannot confirm seller dialogue"
        end
    end
    if not waitFor(token,step,5,function() return ms.IsOpen and shown(sellGui.MiscSell.Frame) end) then return false,"Waiting for ore seller" end
    local view=sellGui.MiscSell.Frame
    if not allowed() or next(ms.Basket) or shown(view.YesNo) then return false,"Check the open basket" end
    ms:SetType("Ore")
    if not stall(token,step,.55) then return false end
    local wanted,types,amount=sellList(ms,counter())
    if not wanted or not types then return false,"Ore selection could not be verified" end
    if types==0 then return false,"Stash full  ·  No eligible ores" end
    if not allowed() or next(ms.Basket) then return false,"Basket changed" end
    ms:SelectAll()
    if not stall(token,step,.25) then return false end
    -- SelectAll includes unstarred targets. Remove them locally, then
    -- compare the entire basket again before either sale click.
    for _,id in ipairs(targetNames) do
        if ms.Basket[id] and not pcall(ms.SetBasketAmount,ms,id,0) then
            ms:UnselectAll()
            return false,"Cannot exclude target ores"
        end
    end
    local function verified()
        if not allowed() or not ms.IsOpen or not shown(view) then return false end
        local expected=sellList(ms,counter())
        local count,quantity,price=ms:GetTotals()
        return sameAmounts(expected,wanted) and sameAmounts(ms.Basket,wanted) and count==types and quantity==amount
           and type(price)=="number" and price>0
    end
    if not verified() then
        ms:UnselectAll()
        return false,"Basket mismatch  ·  Sale cancelled"
    end
    say("Selling "..amount.." non-favorite ores")
    if not click(token,step,view.Accept,function() return verified() and not shown(view.YesNo) end) then
        return false,"Sale button unavailable"
    end
    local function changed()
        local nextState=counter()
        if not nextState or nextState.used>=info.used then return false end
        for id in pairs(wanted) do if (nextState.bag[id] or 0)>0 then return false end end
        return true
    end
    waitFor(token,step,4,function() return shown(view.YesNo) or changed() end)
    if not changed() and valid(token,step) and shown(view.YesNo) then
        stall(token,step,.55)
        local confirm=view.YesNo.Frame.Buttons.Yes
        if not click(token,step,confirm,function()
            return shown(view.YesNo) and verified() and view.YesNo.Frame.Description.Text:lower():find("sell",1,true)~=nil
        end) then return false,"Sale confirmation needs review" end
    end
    if not waitFor(token,step,8,changed) then return false,"Sale unconfirmed  ·  Check stash" end
    app.sold+=amount
    if ms.IsOpen and not next(ms.Basket) then ms:Close() end
    return true
end

-- Several Ore models can share the same name. Only use this rock's
-- revealed models, never the static loot pool or the player's inventory.
local function orePreview(rock)
    local visible=false
    for _,item in ipairs(rock:GetChildren()) do
        if item.Name=="Ore" and item:IsA("Model") then
            visible=true
            local id=item:GetAttribute("Ore")
            if targetOres[id] then return id,true end
        end
    end
    return nil,visible
end
local function rockAction(v,margin)
    local hp=v:GetAttribute("Health")
    if not hp or hp<=0 then return "skip" end
    if v.Name=="Moon Stone" then return "clear" end
    local full=v:GetAttribute("MaxHealth")
    if v.Name~="Eclipse Rock" or not full or full<=0 then return "skip" end
    local ore,visible=orePreview(v)
    if hp>=full then
        -- Regeneration can restore HP before the old preview disappears.
        if visible then return "skip" end
        app.resting[v]=nil
    elseif app.resting[v] then
        -- Accept a late reveal only while the same roll is still damaged.
        if not ore or hp>app.resting[v] then return "skip" end
        app.resting[v]=nil
    end
    if ore then return "finish",ore end
    if visible or hp<=full*config.PreviewHealth or hp<=(margin or 0) then return "hold" end
    return "sample"
end
local function pickRock(list,root)
    local choice,weight,resting
    for _,v in ipairs(list) do
        local action=rockAction(v)
        if action=="skip" then
            resting=true
        elseif not app.missed[v] or app.missed[v]<=os.clock() then
            local w=(v.Hitbox.Position-root.Position).Magnitude
            if action=="finish" then w-=2000 end
            if config.EclipseFirst and action=="clear" then w+=1000 end
            if not choice or w<weight then choice,weight=v,w end
        end
    end
    return choice,resting
end
local function pickaxePower()
    local stats=pc.Replica and pc.Replica.Data
    local pick=stats and stats.Equipped and stats.Equipped.Pickaxe
    local module=data:FindFirstChild("Equipments")
    if not pick or not module then return end
    local ok,power=pcall(function() return require(module):CalculatePickaxeDamage(pick,player.Character) end)
    if ok and type(power)=="number" and power>0 then return power end
end
local function atRock(token,step,v)
    local r=rig()
    local box=v:FindFirstChild("Hitbox")
    if not box or not r then return false end
    local pt=box.Position
    local away=(r.Position-pt)*flat
    local axis=away.Magnitude>.01 and away.Unit or Vector3.xAxis
    local radius=math.clamp(math.min(box.Size.X,box.Size.Z)*.5+2.4,4.8,8.2)
    if horizontal(r.Position,pt)<=radius+1.25 and math.abs(r.Position.Y-pt.Y)<9 then return true end
    for _,angle in ipairs({0,1.3,-1.3,math.pi}) do
        if not valid(token,step) or not v.Parent or not box.Parent then return false end
        local aim=pt+CFrame.Angles(0,angle,0):VectorToWorldSpace(axis)*radius
        local landing=ground(aim,pt.Y+5,24,v)
        if landing and navigate(token,step,landing,1.6,1) and horizontal(r.Position,pt)<=radius+2.3 then return true end
    end
    return false
end
local function breakRock(token,step,v)
    local r=rig()
    local bed=v.Parent
    local hitbox=v:FindFirstChild("Hitbox")
    local function exists()
        return v.Parent==bed and v:IsDescendantOf(workspace) and hitbox and hitbox.Parent==v and (v:GetAttribute("Health") or 0)>0
    end
    if not exists() or rockAction(v)=="skip" then return true end
    local eclipse=v.Name=="Eclipse Rock"
    local power=eclipse and pickaxePower()
    if eclipse and not power then return false,"Cannot verify pickaxe power" end
    local margin=power and power*2.5 or 0
    say("Approaching "..v.Name)
    if not atRock(token,step,v) then return false,"path" end
    if not exists() then return true end
    viewTarget(r,hitbox.Position)
    local hp=v:GetAttribute("Health")
    local last=os.clock()
    local nextFace=0
    while valid(token,step) and exists() do
        local st=counter()
        if not st then return false,"Waiting for stash data" end
        if st.used>=st.capacity then return true end
        if horizontal(r.Position,hitbox.Position)>11 then return false,"path" end
        local current=v:GetAttribute("Health")
        if current<hp then
            margin=math.max(margin,(hp-current)*2)
            last=os.clock()
        elseif eclipse and current>hp then
            -- Stop on a health reset, even after a previously matched preview.
            if current<v:GetAttribute("MaxHealth") then app.resting[v]=hp end
            return true
        end
        hp=current
        local action,ore=rockAction(v,margin)
        if action=="skip" then return true end
        if action=="hold" then
            if current>=v:GetAttribute("MaxHealth") then return false,"Pickaxe too strong to preview safely" end
            say("Checking Eclipse Rock ores")
            -- Child models and their attributes can arrive on different frames.
            waitFor(token,step,1.2,function()
                return not exists() or orePreview(v)~=nil or v:GetAttribute("Health")~=current
            end)
            if not valid(token,step) or not exists() then return true end
            if v:GetAttribute("Health")~=current then continue end
            action,ore=rockAction(v,margin)
            if action~="finish" then
                app.resting[v]=current
                say("No target  ·  Letting rock regenerate")
                return true
            end
        end
        if os.clock()-last>8 then return false,"No mining damage. Check pickaxe or range." end
        if os.clock()>=nextFace then
            face(token,step,hitbox.Position,.13)
            nextFace=os.clock()+2
        end
        local function safeSwing()
            if not valid(token,step) or not exists() or v:GetAttribute("Health")~=current then return false end
            local nextAction=rockAction(v,margin)
            if nextAction~=action or horizontal(r.Position,hitbox.Position)>11 then return false end
            local info=counter()
            return info and info.used<info.capacity
        end
        if not safeSwing() then task.wait(.05) continue end
        say((ore or v.Name).."  ·  "..math.ceil(current).." HP")
        if not useTool(token,step,"Pickaxe",safeSwing) then
            task.wait(.2)
        elseif eclipse then
            -- Allow the previous hit to replicate before deciding on another one.
            waitFor(token,step,1.5,function()
                return not exists() or v:GetAttribute("Health")~=current
            end)
        end
        task.wait(.16)
    end
    if valid(token,step) then stall(token,step,.6) end
    return true
end
local function mine(token,step)
    local list=rocks()
    if miningOnly and #list==0 then
        say("Waiting for nearby rocks")
        task.wait(.75)
        return true
    end
    local st=counter()
    if not st then return false,"Waiting for stash data" end
    if st.used>=st.capacity then
        if miningOnly and not config.AutoSell then
            say("Stash full  ·  Free space to resume")
            task.wait(1)
            return true
        end
        return sellFull(token,step)
    end
    if #list==0 then
        say("Waiting for rock respawns")
        task.wait(1)
        return true
    end
    local r=rig()
    local rock,resting=pickRock(list,r)
    if not rock then
        say(resting and "Waiting for full regeneration" or "Rechecking routes to the rocks")
        task.wait(1)
        return true
    end
    local ok,reason=breakRock(token,step,rock)
    if reason=="path" then
        app.missed[rock]=os.clock()+18
        say("Path blocked  ·  Trying another rock")
        return false
    end
    return ok,reason
end

-- Mining is self-contained. The rock and tool guards only check that this
-- worker is still active, the character is alive and the target is current.
local function runMiner(token)
    while valid(token,"mine") do
        local ok,reason=mine(token,"mine")
        if not valid(token,"mine") then break end
        if not ok and reason then
            if reason=="Waiting for stash data" or reason=="Cannot verify pickaxe power" then
                say(reason)
                task.wait(1)
                continue
            end
            return false,reason
        end
        task.wait(ok and .08 or .35)
    end
    return false,"Mining stopped"
end

-- This is the generated escape course, not the moving pillars at the Sun Gate.
-- Use the actual stone centers and the floor under them. The models pivot far
-- below the walkable surface, and a straight path to the door clips the edges.
local function orderedPads(folder)
    local list={}
    for _,part in ipairs(folder:GetChildren()) do
        local index=tonumber(part.Name:match("^EscapeStone(%d+)$"))
        if index and part:IsA("PVInstance") then
            list[#list+1]={index=index,part=part}
        end
    end
    table.sort(list,function(a,b) return a.index<b.index end)
    return list
end
-- A model pivot may be under the collapsing floor, well away from the
-- stone itself. Aim at the collidable top and only accept hits on this pad.
local function padAnchor(pad)
    local top=pad:FindFirstChild("Cube_cell",true)
    if top and top:IsA("BasePart") and top.CanCollide then return top.Position end
    if pad:IsA("BasePart") then return pad.Position end
    return pad:GetBoundingBox().Position
end
local function padSurface(pad,axis,top)
    local filter=RaycastParams.new()
    filter.FilterType=Enum.RaycastFilterType.Include
    filter.FilterDescendantsInstances={pad}
    filter.RespectCanCollide=true
    local function surface(v)
        local hit=workspace:Raycast(v*flat+up*top,-up*54,filter)
        if hit and hit.Normal.Y>.55 then return hit.Position+up*2.8 end
        return nil
    end
    local side=axis:Cross(up)
    local anchor=padAnchor(pad)
    for _,offset in ipairs({Vector3.zero,axis*4,axis*(-4),side*5,side*(-5),axis*8,axis*(-8)}) do
        local point=surface(anchor+offset)
        if point then
            local clear=true
            for _,offset in ipairs({side*2,side*(-2),axis*2,axis*(-2)}) do
                local near=surface(point+offset)
                if not near or math.abs(near.Y-point.Y)>3 then clear=false break end
            end
            if clear then
                local floor=ground(point,top,54)
                if floor and math.abs(floor.Y-point.Y)<2 then
                    return point
                end
            end
        end
    end
    return nil
end
-- Break long walks at supported points. Measure the actual gap, not the
-- distance between the centers of the two models.
local function escapeLeg(origin,destination,sample)
    local delta=(destination-origin)*flat
    local dist=delta.Magnitude
    if dist<.1 then return destination end
    local dir=delta.Unit
    local lip,arrival,nearby
    local prev=origin
    for d=1,math.ceil(dist) do
        local p=sample(origin+dir*math.min(d,dist))
        if not lip then
            if not p or p.Y<prev.Y-3.8 or p.Y>prev.Y+4 then
                lip=d-1
                if lip>22 then return sample(origin+dir*math.min(20,lip-8)) end
            else
                prev=p
                if d==20 then nearby=p end
            end
        end
        if lip then
            if p and p.Y>=destination.Y-3 and p.Y<=origin.Y+5 then
                arrival=d
                break
            end
            if d-lip>12 then return end
        end
    end
    if not lip then
        if dist>32 then return nearby end
        return destination
    end
    if not arrival or arrival-lip>13 then return end
    if dist-arrival>15 then
        local mid=sample(origin+dir*(arrival+7))
        if not mid or mid.Y<destination.Y-3 or mid.Y>origin.Y+5 then return end
        return mid,math.max(0,lip-2.2)
    end
    return destination,math.max(0,lip-2.2)
end
local function escapeWaypoint(origin,landing,sample)
    local point,jumpAt=escapeLeg(origin,landing,sample)
    if point then return point,jumpAt end
    -- A diagonal can clip a corner. Look for a supported approach on
    -- either side before giving up on this crossing.
    local delta=(landing-origin)*flat
    if delta.Magnitude<4 then return end
    local side=delta.Unit:Cross(up)
    for _,shift in ipairs({4,-4,8,-8}) do
        local spot=sample(landing+side*shift)
        if spot and math.abs(spot.Y-landing.Y)<2.5 then
            local near=sample(spot+side*1.8)
            local far=sample(spot-side*1.8)
            local back=sample(spot-delta.Unit*2)
            if near and far and back and math.abs(near.Y-spot.Y)<2.5 and math.abs(far.Y-spot.Y)<2.5
               and math.abs(back.Y-spot.Y)<2.5 then
                local direct,anotherJump=escapeLeg(spot,landing,sample)
                if direct and not anotherJump then
                    local alternate,takeoff=escapeLeg(origin,spot,sample)
                    if alternate then return alternate,takeoff end
                end
            end
        end
    end
    return nil
end
local function crossPad(token,step,landing)
    if not landing or not valid(token,step) then return false end
    local r,h=rig()
    for _=1,5 do
        local origin=r.Position
        if horizontal(origin,landing)<=3 and math.abs(origin.Y-landing.Y)<5 then return true end
        local top=math.max(origin.Y,landing.Y)+6
        local function sample(v)
            return ground(v,top,top-math.min(origin.Y,landing.Y)+9)
        end
        local point,jumpAt=escapeWaypoint(origin,landing,sample)
        if not point or not valid(token,step) then return false end
        local delta=(point-origin)*flat
        if delta.Magnitude<.1 then return false end
        local dir=delta.Unit
        local jumped=false
        local deadline=os.clock()+3.4
        local arrived=false
        repeat
            Run.RenderStepped:Wait()
            if not valid(token,step) or r.Position.Y<point.Y-9 then break end
            local remaining=(point-r.Position)*flat
            if remaining.Magnitude<2.6 and h.FloorMaterial~=Enum.Material.Air then
                arrived=math.abs(r.Position.Y-point.Y)<5
                break
            end
            h:Move(remaining.Magnitude>.65 and remaining.Unit or Vector3.zero,false)
            if jumpAt and not jumped and (r.Position-origin):Dot(dir)>=jumpAt and h.FloorMaterial~=Enum.Material.Air then
                h.Jump=true
                jumped=true
            end
        until os.clock()>deadline
        if app.epoch==token and r.Parent then h:Move(Vector3.zero,false) end
        if not arrived or not valid(token,step) then return false end
        if horizontal(point,landing)<.1 then return true end
    end
    return false
end
local function escape(token)
    local lv=level()
    local m=lv.Markers
    local center=m.Pillars.Position
    local gate=m.Door_B.Position
    local r=rig()
    local dir=((gate-center)*flat).Unit
    local distance=horizontal(center,gate)
    say("Finding the escape stones")
    local folder
    if not waitFor(token,6,2.6,function()
        folder=lv:FindFirstChild("DungeonEscapeObby")
        return folder and #orderedPads(folder)>=3
    end) then return false end
    local pads=orderedPads(folder)
    local first=padAnchor(pads[1].part)
    local axis=((first-center)*flat).Unit
    if (r.Position-center):Dot(dir)<58 then
        local lead=ground(center+axis*72,303,24)
        if not lead or not navigate(token,6,lead,3,2) then return false end
    end
    -- More pads can finish spawning during the approach.
    pads=orderedPads(folder)
    if #pads<3 or #pads>8 then return false end
    for i,pad in ipairs(pads) do
        if not valid(token,6) or not pad.part.Parent or pad.index~=i then return false end
        -- Replanning must not wait for a stone already behind us to rise again.
        if (padAnchor(pad.part)-r.Position):Dot(dir)>-7 then
            local landing
            if not waitFor(token,6,.8,function()
                if not pad.part.Parent then return false end
                landing=padSurface(pad.part,dir,gate.Y+8)
                return landing~=nil
            end) then return false end
            if (landing-r.Position):Dot(dir)>3 then
                say("Escape stone  ·  "..i.." / "..#pads)
                if not crossPad(token,6,landing) then return false end
            end
        end
    end
    if not valid(token,6) then return false end
    if (gate-r.Position):Dot(dir)>distance*.28 then
        local last=padAnchor(pads[#pads].part)
        local shore
        for dy=31,21,-2 do
            shore=ground(last+dir*dy,285,31,folder)
            if shore then break end
        end
        if not shore or not crossPad(token,6,shore) then return false end
    end
    say("Approaching the Moon Gate")
    return navigate(token,6,ground(gate,289,42),3,2)
end
local function run(token)
    if game.PlaceId~=place then return enter(token) end
    say("Checking the dungeon")
    if not waitFor(token,nil,35,function()
        local phase=routeStage(true)
        return phase and rig()
    end) then return false,"No active Eclipse Temple run" end
    local initial,tier=routeStage(true)
    if not initial then return false,"Waiting for dungeon progress" end
    if initial>9 then return false,"Arena entered  ·  Mining stopped" end
    if not counter() then return false,"Stash controller is not ready" end
    app.runTier=tier
    app.waitMine=app.waitMine or initial==9 or #Players:GetPlayers()>1
    local instance=app.checkpoint
    if not app.waitMine then task.spawn(defend,token) end
    local previous,failures,checkpoint=nil,0,nil
    while valid(token) do
        local step,liveTier,stale=routeStage(true)
        if not step and rig() and app.checkpoint==instance and workspace:GetAttribute("DungeonRun")==name then
            -- Replication can briefly clear the step as the party changes.
            if not app.waitMine or previous==9 then stopMoving() end
            say("Waiting for dungeon progress")
            waitFor(token,nil,5,function()
                step,liveTier,stale=routeStage(true)
                return step or not rig() or app.checkpoint~=instance
            end)
            if not valid(token) then return false end
        end
        if not step or not rig() then return false,"Run ended  ·  No automatic retry" end
        if liveTier~=tier or app.checkpoint~=instance then return false,"Dungeon changed" end
        if step>9 then return false,"Arena entered  ·  Mining stopped" end
        if not app.waitMine and (step==9 or #Players:GetPlayers()>1) then
            app.waitMine=true
            stopMoving()
        end
        local progress=workspace:GetAttribute("DungeonProgress")
        local goal=workspace:GetAttribute("DungeonGoal")
        local clearing=workspace:GetAttribute("DungeonClean")
        if step~=previous or progress~=checkpoint then failures=0 end
        if app.waitMine and step<9 then
            -- Leave all puzzle input to the carry, even when they leave
            -- just before the last progress update arrives.
            say("Waiting for the mine to open")
            task.wait(.25)
            continue
        end
        local solved=not clearing and (step==2 or step==4 or step==5 or step==8)
            and type(goal)=="number" and goal>0 and type(progress)=="number" and progress>=goal
        if stale or solved or (step==9 and clearing)
            or (step<9 and not (level() and level():FindFirstChild("Markers"))) then
            say("Waiting for dungeon progress")
            task.wait(.25)
            continue
        end
        if not valid(token,step) then task.wait(.1) continue end
        local ok,reason
        if step==4 and previous~=4 then
            task.spawn(sanctumGuard,token)
            if not clearing then
                waitFor(token,4,3,function()
                    local r=rig()
                    return r and horizontal(r.Position,level().Markers.Pillars.Position)<57
                end)
            end
        end
        if clearing then
            ok=cleanup(token,step)
        elseif step==1 then
            say("Reaching Pillar Hall")
            ok=approach(token,1,"Goal_Hall")
        elseif step==2 then
            ok=lions(token)
        elseif step==3 then
            ok,reason=sanctum(token)
        elseif step==4 or step==5 or step==8 then
            if valid(token,step) then ok=charge(token) end
        elseif step==6 then
            ok=escape(token)
        elseif step==7 then
            say("Passing the Moon Gate")
            ok=approach(token,7,"Goal_Gallery",299)
        elseif step==9 then
            -- Remain in the mining area. Do not walk into Goal_Arena.
            ok,reason=mine(token,9)
        else
            return false,"Unknown dungeon step"
        end
        if reason and not ok and valid(token,step) then return false,reason end
        if not valid(token) then return false end
        if not ok and valid(token,step) then
            failures+=1
            if failures>=(step==2 and 14 or 5) then return false,"Route paused  ·  Check step "..step end
        else failures=0 end
        previous=step
        checkpoint=progress
        task.wait(ok and .08 or .42)
    end
end

-- One compact panel, scaled against the usable desktop/mobile viewport.
local function buildPanel(start,stop)
    local function rgb(hex) return Color3.fromHex(hex) end
    local white=rgb("F5F4FC")
    local dim=rgb("ABAAC2")
    local faint=rgb("85849F")
    local gold=rgb("FFD17E")
    local violet=rgb("B8A1FF")
    local dark=rgb("151522")
    local raised=rgb("212134")
    local mint=rgb("83E6C2")
    local function put(kind,parent,props)
        local v=Instance.new(kind)
        for k,x in pairs(props) do v[k]=x end
        v.Parent=parent
        return v
    end
    local function round(v,n)
        put("UICorner",v,{CornerRadius=UDim.new(0,n)})
        return v
    end
    local function box(parent,x,y,w,h,color,radius)
        local frame=put("Frame",parent,{Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),
            BackgroundColor3=color,BorderSizePixel=0})
        if radius then round(frame,radius) end
        return frame
    end
    local function label(parent,x,y,w,h,s,size,col,bold,align)
        return put("TextLabel",parent,{Text=s,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),
            BackgroundTransparency=1,TextColor3=col,TextSize=size,TextTruncate=Enum.TextTruncate.AtEnd,
            Font=bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
            TextXAlignment=align or Enum.TextXAlignment.Left})
    end
    local function button(parent,x,y,w,h,s,size,col,bg)
        local b=put("TextButton",parent,{Text=s,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),
            AutoButtonColor=true,TextColor3=col,TextSize=size,Font=Enum.Font.GothamBold,
            BackgroundTransparency=bg and 0 or 1,BackgroundColor3=bg or dark,BorderSizePixel=0})
        return round(b,10)
    end
    local function link(signal,callback)
        table.insert(app.links,signal:Connect(callback))
    end
    local controls={}
    local function bind(b,action)
        local last=-1
        local source
        local function activate(kind)
            local now=os.clock()
            if (kind~=source and now-last<.2) or env[key]~=app then return end
            last=now
            source=kind
            action()
        end
        controls[b]=function() activate("pointer") end
        link(b.Activated,function() activate("button") end)
    end
    local old=screen:FindFirstChild(key)
    if old then old:Destroy() end
    local sg=put("ScreenGui",screen,{Name=key,ResetOnSpawn=false,DisplayOrder=45,
        ZIndexBehavior=Enum.ZIndexBehavior.Sibling,IgnoreGuiInset=false})
    app.screen=sg
    local canvas=put("Frame",sg,{BackgroundTransparency=1,Size=UDim2.fromScale(1,1)})
    local w,h=348,406
    local panel=box(canvas,16,16,w,h,dark,18)
    panel.Active=true
    put("UIStroke",panel,{Color=rgb("45415C"),Thickness=1.3})
    local scale=put("UIScale",panel,{Scale=1})
    local head=box(panel,0,0,w,65,dark,18)
    head.Active=true
    local halo=box(head,17,15,36,36,rgb("393045"),18)
    box(halo,3,3,30,30,gold,16)
    box(halo,9,2,26,26,dark,15)
    box(halo,25,6,4,4,gold,2)
    label(head,64,11,190,24,"Eclipse Temple",18,white,true)
    local subtitle=label(head,65,35,191,17,"",11,violet,true)
    local fold=button(head,259,11,36,40,"–",21,dim)
    local close=button(head,301,11,36,40,"×",22,dim)
    local body=box(panel,0,65,w,h-65,dark,18)
    local card=box(body,15,0,318,91,raised,13)
    put("UIGradient",card,{Color=ColorSequence.new(rgb("FFF4FD"),rgb("D6D6EC")),Rotation=10})
    local counts={}
    for i,id in ipairs(targetNames) do
        local y=9+(i-1)*26
        label(card,13,y,98,21,id,13,gold,true)
        counts[id]=label(card,111,y,46,21,"—",13,white,true,Enum.TextXAlignment.Right)
    end
    box(card,168,12,1,67,rgb("43415D"))
    local rockN=label(card,181,9,123,21,"—",13,white,true,Enum.TextXAlignment.Right)
    local moonN=label(card,181,35,123,21,"—",13,white,true,Enum.TextXAlignment.Right)
    label(card,181,9,100,21,"Eclipse Rock",12,dim,false)
    label(card,181,35,100,21,"Moon Stone",12,dim,false)
    local gain=label(card,181,61,123,21,"This run   +0",12,mint,true)
    label(body,18,102,110,20,"Stash",13,white,true)
    local used=label(body,132,102,197,20,"Syncing",13,dim,false,Enum.TextXAlignment.Right)
    local bar=box(body,18,129,312,6,rgb("343349"),3)
    local fill=box(bar,0,0,0,6,violet,3)
    local function switch(y,title,option)
        local b=button(body,14,y,320,37,"",13,white)
        label(b,4,0,244,37,title,13,white,false)
        local track=box(b,271,7,44,23,raised,12)
        local dot=box(track,3,3,17,17,white,9)
        local function redraw()
            local on=config[option]
            track.BackgroundColor3=on and violet or rgb("414157")
            dot.Position=UDim2.fromOffset(on and 24 or 3,3)
            dot.BackgroundColor3=on and dark or dim
        end
        bind(b,function()
            if app.search then return end
            config[option]=not config[option]
            redraw()
        end)
        redraw()
    end
    switch(145,"Prioritize Eclipse Rocks","EclipseFirst")
    switch(181,"Sell ores when full","AutoSell")
    local inTemple=not miningOnly and game.PlaceId==place
    local stageNames={"Pillar Hall","Lion puzzle","Sun Gate","Pillar charge","Central pillar",
        "Escape stones","Moon Gate","Gallery statues","Mining area"}
    local progressLine=label(body,18,216,312,30,"",13,violet,true,Enum.TextXAlignment.Center)
    if not miningOnly and not inTemple then
        local function arrow(x,text,offset)
            local b=button(body,x,216,38,30,text,19,violet,raised)
            bind(b,function()
                if app.on or app.search then return end
                entryTier=(entryTier-1+offset)%#tierNames+1
                app.refresh()
            end)
        end
        arrow(15,"‹",-1)
        arrow(295,"›",1)
        progressLine.Position=UDim2.fromOffset(55,216)
        progressLine.Size=UDim2.fromOffset(238,30)
    end
    local point=box(body,19,254,7,7,faint,4)
    local status=label(body,34,245,300,24,"Ready",13,dim,false)
    local main=button(body,15,279,318,46,"Start",15,dark,gold)
    local mini=false
    local dragged=false
    local function resize()
        local s=canvas.AbsoluteSize
        if s.X<1 or s.Y<1 then return end
        local k=math.min(1.08,(s.X-20)/w,(s.Y-16)/h)
        k=math.max(.1,k)
        scale.Scale=k
        local bh=mini and 65 or h
        panel.Size=UDim2.fromOffset(w,bh)
        local x=dragged and panel.Position.X.Offset or 12
        local y=dragged and panel.Position.Y.Offset or (s.Y-h*k)*.5
        panel.Position=UDim2.fromOffset(math.clamp(x,4,math.max(4,s.X-w*k-4)),math.clamp(y,4,math.max(4,s.Y-bh*k-4)))
    end
    local held,origin,anchor
    local pressed,pressedOn,at
    local function hit(e)
        if GuiService.MenuIsOpen or Input:GetFocusedTextBox() then return end
        for _,obj in ipairs(screen:GetGuiObjectsAtPosition(e.Position.X,e.Position.Y)) do
            if obj:IsA("GuiButton") and obj.Active then return obj end
            if obj==head then return head end
            if obj:IsA("GuiObject") and obj.Active and obj~=panel then return end
        end
    end
    link(Input.InputBegan,function(e)
        if e.UserInputType~=Enum.UserInputType.MouseButton1 and e.UserInputType~=Enum.UserInputType.Touch then return end
        local target=hit(e)
        if target==head then
            held=e
            origin=e.Position
            anchor=panel.Position
        elseif target and controls[target] then
            pressed=e
            pressedOn=target
            at=e.Position
        end
    end)
    link(Input.InputChanged,function(e)
        if held and (held==e or (held.UserInputType==Enum.UserInputType.MouseButton1 and e.UserInputType==Enum.UserInputType.MouseMovement)) then
            local d=e.Position-origin
            if d.Magnitude<4 then return end
            dragged=true
            panel.Position=UDim2.fromOffset(anchor.X.Offset+d.X,anchor.Y.Offset+d.Y)
            resize()
        end
    end)
    link(Input.InputEnded,function(e)
        if held==e or (held and held.UserInputType==Enum.UserInputType.MouseButton1 and e.UserInputType==held.UserInputType) then held=nil end
        if pressed==e or (pressed and pressed.UserInputType==Enum.UserInputType.MouseButton1 and e.UserInputType==pressed.UserInputType) then
            local target=pressedOn
            pressed=nil
            pressedOn=nil
            if hit(e)==target and (at-e.Position).Magnitude<14 then controls[target]() end
        end
    end)
    link(canvas:GetPropertyChangedSignal("AbsoluteSize"),resize)
    bind(fold,function()
        mini=not mini body.Visible=not mini fold.Text=mini and "+" or "–" resize()
    end)
    bind(close,function() app.destroy(false) end)
    bind(main,function() if app.on then stop("Stopped") else start() end end)
    resize()
    local function number(n)
        local s=tostring(math.floor(n))
        local out=s:reverse():gsub("(%d%d%d)","%1,"):reverse():gsub("^,","")
        return out
    end
    local function refresh()
        local list,ec,mc=rocks()
        local phase,tier,stale
        if not miningOnly then phase,tier,stale=routeStage(true,list) end
        local st=counter()
        if st then
            for id,field in pairs(counts) do field.Text=number(st.bag[id] or 0) end
            gain.Text="This run   +"..number(math.max(0,st.targets-(app.baseline or st.targets)))
            used.Text=number(st.used).." / "..number(st.capacity)
            fill.Size=UDim2.new(math.clamp(st.used/st.capacity,0,1),0,1,0)
            fill.BackgroundColor3=st.used>=st.capacity and gold or violet
        end
        rockN.Text=(miningOnly or phase) and tostring(ec) or "—"
        moonN.Text=(miningOnly or phase) and tostring(mc) or "—"
        point.BackgroundColor3=app.on and mint or faint
        status.Text=app.note
        local stage=inTemple and (tierNames[tier] or "Loading") or tierNames[entryTier]
        local party=inTemple and #Players:GetPlayers()>1
        local detail=stage:upper().."  /  "..(party and "PARTY" or "SOLO")
        local action
        if miningOnly then
            detail="MINING ONLY"
            progressLine.Text=#list==1 and "1 rock nearby" or #list.." rocks nearby"
            action="Start mining"
        elseif not inTemple then
            progressLine.Text="Solo difficulty  ·  "..stage
            action="Start "..stage.." Solo"
        else
            if phase then detail=detail.."  /  STEP "..phase end
            local progress,goal=workspace:GetAttribute("DungeonProgress"),workspace:GetAttribute("DungeonGoal")
            local line=phase and (stageNames[phase] or "Arena") or "Waiting for dungeon progress"
            if phase==9 then
                line="Mining area  ·  Puzzles complete"
            elseif stale then
                line=line.."  ·  Syncing"
            elseif phase and phase<9 and type(progress)=="number" and type(goal)=="number" and goal>0 then
                line=line.."  ·  "..progress.." / "..goal
            end
            progressLine.Text=line
            action=phase==9 and "Start mining" or (party and "Wait for mine" or "Start route")
        end
        subtitle.Text=mini and (app.on and app.note or "Stopped") or detail
        main.Text=app.on and "Stop" or action
        main.BackgroundColor3=app.on and rgb("F6A09D") or gold
    end
    app.refresh=refresh
    task.spawn(function()
        while sg.Parent and env[key]==app do
            refresh()
            task.wait(.35)
        end
    end)
end

local function stop(message,preserve)
    if app.deathLink then app.deathLink:Disconnect() app.deathLink=nil end
    local searching=app.search
    app.search=nil
    local active=app.on
    app.on=false
    app.runTier,app.waitMine=nil,nil
    app.lureTarget=nil
    app.pullToken=nil
    app.epoch+=1
    if active then
        stopMoving()
        if not preserve and not miningOnly then mark(false) end
        if not preserve and searching then
            pcall(function()
                local s=searching.State
                if s.Activity==name and tierId(s.Tier)==entryTier and s.Squad==1 and s.Mode=="Searching" then searching:Cancel() end
            end)
        end
    end
    say(message or "Stopped")
    if app.refresh then app.refresh() end
end
app.destroy=function(preserve)
    stop("Stopped",preserve)
    for _,link in ipairs(app.links) do link:Disconnect() end
    if app.screen then app.screen:Destroy() end
    if env[key]==app then env[key]=nil end
end
local function start()
    if app.on then return end
    app.epoch+=1
    app.on=true
    app.runTier=nil
    app.waitMine=not miningOnly and game.PlaceId==place and #Players:GetPlayers()>1
    app.sold=0
    app.missed=setmetatable({},{__mode="k"})
    local r,h=rig()
    if not r or (not miningOnly and game.PlaceId==place and screen:FindFirstChild("RaidRewards") and screen.RaidRewards.Enabled) then
        stop("Run ended  ·  No automatic retry")
        return
    end
    if h.Died then
        local startingEpoch=app.epoch
        if app.deathLink then app.deathLink:Disconnect() end
        app.deathLink=h.Died:Connect(function()
            if app.on and app.epoch==startingEpoch then
                app.checkpoint=nil
                stop("Run ended  ·  No automatic retry")
            end
        end)
    end
    local snapshot=counter()
    app.baseline=snapshot and snapshot.targets
    local token=app.epoch
    say(miningOnly and "Looking for nearby rocks" or game.PlaceId==place and "Checking the dungeon" or "Starting "..tierNames[entryTier].." Solo")
    if app.refresh then app.refresh() end
    task.spawn(function()
        local ok,why,reason=pcall(miningOnly and runMiner or run,token)
        if app.epoch~=token then return end
        if not ok then
            app.lastError=tostring(why)
            warn("[Eclipse] "..app.lastError)
            stop("Paused  ·  "..(app.lastError:match(":%d+: (.+)") or app.lastError))
        else stop(reason or "Stopped") end
    end)
end
local autostart=miningOnly or resume()
buildPanel(start,stop)
if autostart then start() end
