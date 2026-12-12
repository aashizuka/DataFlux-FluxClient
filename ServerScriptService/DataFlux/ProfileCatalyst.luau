local ProfileCatalyst = {}

local players = game:GetService("Players")
local serverScriptService = game:GetService("ServerScriptService")
local profileStoreModule = require(script.Parent.ProfileStore) 

function ProfileCatalyst:Load(player, dataStoreName, baseData)
	local dataKey = "testVersion"
	local profileStore =  profileStoreModule.New(dataStoreName, baseData)
	local profile = profileStore:StartSessionAsync(`{player.UserId}`, {
		Cancel = function()
			return player.Parent ~= players
		end,
	})
	
	if profile ~= nil then
		profile:AddUserId(player.UserId)
		profile:Reconcile()
		
		if ProfileCatalyst[dataStoreName] == nil then
			ProfileCatalyst[dataStoreName] = {}
		end

		profile.OnSessionEnd:Connect(function()
			ProfileCatalyst[dataStoreName][player] = nil
			player:Kick(`Profile session end - Please rejoin`)
		end)
		
		if player:IsDescendantOf(players) then
			ProfileCatalyst[dataStoreName][player] = profile
		else
			profile:EndSession()
		end
	else
		player:Kick(`Profile load fail - Please rejoin`)
	end
end

function ProfileCatalyst:Save(player, dataStoreName, endSession)
	local profile = ProfileCatalyst[dataStoreName] and ProfileCatalyst[dataStoreName][player]
	
	if profile ~= nil then
		profile:Save()
		
		if endSession then
			profile:EndSession()
		end
	end
end

function ProfileCatalyst:SetAutosaveInterval(interval:number)
	profileStoreModule:SetAutosavePeriod(interval)
end

return ProfileCatalyst
