
type className = "NumberValue"|"StringValue"|"BoolValue"|"CFrameValue"|"Vector3Value"
|"Color3Value"|"Folder"|"ObjectValue"|"ValueBase"|"Player"

export type Changed = {
	Connect: (self: Changed, func: (NewValue: any) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type ChildAdded = { --
	Connect: (self: ChildAdded, func: (Child: ReadOnlyEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type ChildRemoved = { --
	Connect: (self: ChildRemoved, func: (Child: ReadOnlyEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type DescendantAdded = {
	Connect: (self: DescendantAdded, func: (Descendant: ReadOnlyEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type DescendantRemoved = {
	Connect: (self: DescendantRemoved, func: (Descendant: ReadOnlyEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type Destroying = { --
	Connect: (self: Destroying, func: (Destroyed: ReadOnlyEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type BaseEntry = {
	Name: string, --
	Value: any, --
	AbsoluteValue: any, --
	ClassName: string, --
	UID: string, --
	AssignedStore:string, --
	Parent: ReadOnlyEntry, --
	InstanceConnection:Instance?, --
	childrenData: {ReadOnlyEntry}, --
	attributes: {[string]: any}, --
}

export type ReadOnlyEntry = BaseEntry & {
	GetChildren: (self: ReadOnlyEntry) -> {ReadOnlyEntry}, --
	GetDescendants: (self: ReadOnlyEntry) -> {ReadOnlyEntry},  --
	FindFirstChild: (self: ReadOnlyEntry, ChildName: string, Recursive: boolean?) -> ReadOnlyEntry?, --
	FindFirstChildOfClass: (self: ReadOnlyEntry, ClassName: className, Recursive: boolean?) -> ReadOnlyEntry?, -- 
	FindFirstChildWhichIsA: (self: ReadOnlyEntry, ClassName: className, Recursive: boolean?) -> ReadOnlyEntry?, -- 
	FindFirstAncestor: (self: ReadOnlyEntry, AncestorName: string) -> ReadOnlyEntry?, --
	FindFirstAncestorOfClass: (self: ReadOnlyEntry, ClassName: className) -> ReadOnlyEntry?,--
	FindFirstAncestorWhichIsA: (self: ReadOnlyEntry, ClassName: className) -> ReadOnlyEntry?,--
	FindFirstDescendant: (self: ReadOnlyEntry, DescendantName: string) -> ReadOnlyEntry?,--
	WaitForChild: (self: ReadOnlyEntry, ChildName:string, TimeOut:number?) -> ReadOnlyEntry?,--
	GetAttribute: (self: ReadOnlyEntry, AttributeName:string) -> any, --
	GetAttributes: (self: ReadOnlyEntry) -> {[string]:any},  --
	GetAttributeChangedSignal: (self: ReadOnlyEntry, AttributeName:string) -> {
		Connect: (self: Changed, func: (NewValue: any) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
	},
	IsA: (self: ReadOnlyEntry, ClassName: className) -> boolean, --
	IsDescendantOf: (self: ReadOnlyEntry, Ancestor:ReadOnlyEntry) -> boolean,

	Changed:Changed,
	ChildAdded:ChildAdded,
	ChildRemoved:ChildRemoved,
	DescendantAdded:DescendantAdded,
	DescendantRemoved:DescendantRemoved,
	Destroying:Destroying,
	[string]: ReadOnlyEntry,
}

local loadedStores= {}
local FluxClient = {
	RemoteTransmission = script.Transmission,
	RemoteLoad = script.Load,
	connectionStates = {
		changed = "Changed",
		childAdded = "ChildAdded",
		childRemoved = "ChildRemoved",
		descendantAdded = "DescendantAdded",
		descendantRemoved = "DescendantRemoved",
		attributeChanged = "AttributeChanged",
		destroying = "Destroying"
	}
}

function FluxClient:GetDataKeyFromUID(uid: string)
	-- Pattern: "UID_<userId>_<dataKey>_<timestamp>_<counter>"
	local dataKey = uid:match("^UID_%d+_([%w]+)_%d+_%d")  -- For player UIDs
		or uid:match("^UID_SERVERID_([%w]+)_%d+_%d")  -- For server UIDs

	return dataKey  -- Returns nil if no dataKey exists
end


function FluxClient:GetPlayerFromUID(uid: string)
	-- Extract userId from UID (format: "UID_<userId>_<timestamp>_<counter>")
	local userIdStr = uid:match("^UID_(%d+)_") -- Matches "UID_123456_..."

	if userIdStr then
		local userId = tonumber(userIdStr)
		if userId then
			return game:GetService("Players"):GetPlayerByUserId(userId)
		end
	end
	
	return nil
end

function FluxClient:GetUserIdFromUID(uid: string)
	if not uid then return nil end
	local userIdStr = uid:match("^UID_(%d+)_") -- Matches "UID_123456_..."

	if userIdStr then
		local userId = tonumber(userIdStr)

		return userId
	end
	return nil
end

local proxyData = {}

local DataEntryReadFunctions = {
	GetAttribute = function(dataEntry, AttributeName:string)
		return dataEntry.attributes[AttributeName]
	end,
	GetDescendants = function(dataEntry)
		local descendants = {}
		local i = dataEntry.level + 1

		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(array, level, parentId)
			for id, name in pairs(array) do
				local entry = proxyData[playerKey][id]
				local existingData = loadedStores[playerKey][dataKey][level + 1][id]
				
				if not entry and existingData then
					
					entry = CreateProxy(
						id, level + 1, parentId, rawget(existingData, "childrenData")
					)
				end
				
				descendants[id] = entry
				
				if next(rawget(entry, "childrenData")) then
					recurse(rawget(entry.childrenData), entry.level, entry.UID)
					
					i += 1
				end
			end
		end

		local initialChildren = rawget(dataEntry, "childrenData") -- {id = name}

		recurse(initialChildren, dataEntry.level, dataEntry.UID)

		return descendants
	end,
	FindFirstChild = function(dataEntry, childName: string, recursive: boolean?): ReadOnlyEntry?
		local children = dataEntry.childrenData

		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)
		for uid, name in pairs(children) do
			if name == childName then
				local existingData = loadedStores[playerKey][dataKey][dataEntry.level + 1][uid]

				return proxyData[playerKey][uid] or CreateProxy(uid, dataEntry.level + 1, dataEntry.UID, existingData.childrenData)
			end
		end

		if recursive then
			local descendants = dataEntry:GetDescendants()
			for uid, entry:ReadOnlyEntry in pairs(descendants) do
				if entry.Name == childName then
					return proxyData[playerKey][uid] 
				end
			end
		end

		return nil
	end,
	FindFirstChildOfClass = function(dataEntry, className: className, recursive: boolean?): ReadOnlyEntry?
		local children = rawget(dataEntry, "childrenData")
		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)

		for uid, childName in pairs(children) do
			local entry = proxyData[playerKey][uid]
			if entry and entry.ClassName == className then
				local existingData = loadedStores[playerKey][dataKey][dataEntry.level + 1][uid]
				
				return entry or CreateProxy(uid, dataEntry.level + 1, dataEntry.UID, existingData.childrenData)
			end
		end

		if recursive then
			local descendants = dataEntry:GetDescendants()
			for uid, entry:ReadOnlyEntry in pairs(descendants) do
				if entry.ClassName == className then
					return entry
				end
			end
		end

		return nil
	end,
	FindFirstDescendant = function(dataEntry, descendantName: string): ReadOnlyEntry?
		return dataEntry:FindFirstChild(descendantName, true)
	end,
	FindFirstAncestor = function(dataEntry, ancestorName: string): ReadOnlyEntry?
		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(parent)
			if typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.Name == ancestorName then
				local existingData = loadedStores[playerKey][dataKey][parent.level][parent.UID]
				return proxyData[playerKey][parent.UID] or CreateProxy(parent.UID, parent.level, parent.parentId, existingData.childrenData)
			else
				if newParent then
					local existingData = loadedStores[playerKey][dataKey][parent.level - 1][newParent]
					return recurse(proxyData[playerKey][newParent] or CreateProxy(newParent, parent.level - 1, existingData.childrenData))
				end
			end
		end

		return recurse(dataEntry.Parent)
	end,
	IsDescendantOf = function(dataEntry, ancestor: ReadOnlyEntry): boolean
		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)
		local function recurse(parent)
			if typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.UID == ancestor.UID then
				return true
			else
				if newParent then
					local existingData = loadedStores[playerKey][dataKey][parent.level - 1][newParent]
					return recurse(proxyData[playerKey][newParent] or CreateProxy(newParent, parent.level - 1, existingData.childrenData))
				end
			end
		end

		return recurse(dataEntry.Parent) or false
	end,
	FindFirstAncestorOfClass = function(dataEntry, className: string): ReadOnlyEntry?
		local playerKey, dataKey = FluxClient:GetUserIdFromUID(dataEntry.UID), FluxClient:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(parent)
			if typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.ClassName == className then
				local existingData = loadedStores[playerKey][dataKey][parent.level][parent.UID]
				return proxyData[playerKey][parent.UID] or CreateProxy(parent.UID, parent.level, parent.parentId, existingData.childrenData)
			else
				if newParent then
					local existingData = loadedStores[playerKey][dataKey][parent.level - 1][newParent]
					return recurse(proxyData[playerKey][newParent] or CreateProxy(newParent, parent.level - 1, existingData.childrenData))
				end
			end
		end

		return recurse(dataEntry.Parent) 
	end,
	FindFirstChildWhichIsA = function(dataEntry, className:className, recurse:boolean?)
		return dataEntry:FindFirstChildOfClass(className, recurse)
	end,
	FindFirstAncestorWhichIsA = function(dataEntry, className:className, recurse:boolean?)
		return dataEntry:FindFirstChildOfClass(className, recurse)
	end,
	WaitForChild = function(dataEntry, childName: string, timeout: number?): ReadOnlyEntry?
		local startTime = os.clock()
		local lastWarningTime = startTime
		local isInfiniteWait = timeout == nil

		while true do
			local child = dataEntry:FindFirstChild(childName)
			
			if child then
				return child
			end

			if not isInfiniteWait and (os.clock() - startTime >= timeout) then
				return nil
			end

			if isInfiniteWait and (os.clock() - lastWarningTime >= 5) then
				warn(string.format(
					"Infinite yield possible on DataEntry:WaitForChild('%s')\n%s",
					childName,
					debug.traceback()
					))
				lastWarningTime = os.clock()
			end

			task.wait(0.1)
		end
	end,
	GetChildren = function(dataEntry)
		return dataEntry.childrenData
	end,
	GetFullPath = function(dataEntry)
		local playerKey, dataKey = FluxClient:GetPlayerFromUID(dataEntry.UID).UserId, FluxClient:GetDataKeyFromUID(dataEntry.UID)
		local pathParts = {dataEntry.Name}
		local currentUID = dataEntry.UID
		local currentLevel = dataEntry.level

		while currentLevel > 1 do
			local parentEntry = loadedStores[playerKey][dataKey][currentLevel-1][dataEntry.parentId]
			if not parentEntry then break end

			table.insert(pathParts, 1, parentEntry.Name)
			currentUID = parentEntry.UID
			currentLevel -= 1
		end

		return table.concat(pathParts, "/")
	end,
	GetAttributes = function(dataEntry)
		return dataEntry.attributes
	end,
	IsA = function(dataEntry, ClassName:className)
		return dataEntry.ClassName == ClassName
	end,


}

local storeFunctions = {}

local function FireClientEvent(uid, eventName, ...)
	local playerKey = FluxClient:GetPlayerFromUID(uid).UserId
	local connnections = storeFunctions[playerKey] and storeFunctions[playerKey][uid] and storeFunctions[playerKey][uid][eventName]
	
	if connnections then
		for i, event in pairs(connnections) do
			event(...)
		end
	end
end

local function Connect(dataEntry, func, category)
	local uKey = tick()
	local playerKey = FluxClient:GetUserIdFromUID(dataEntry.UID)
	local entryUID = dataEntry.UID
	local eventData = storeFunctions[playerKey]

	if not eventData then
		storeFunctions[playerKey] = {}
	end

	if not storeFunctions[playerKey][entryUID] then
		storeFunctions[playerKey][entryUID] = {}
	end

	if not storeFunctions[playerKey][entryUID][category] then
		storeFunctions[playerKey][entryUID][category] = {}
	end

	storeFunctions[playerKey][entryUID][category][uKey] = func

	local toDisconnect = {
		Connected = true
	}
	
	function toDisconnect:Disconnect()
		if self.Connected then
			self.Connected = false
			storeFunctions[playerKey][entryUID][category][uKey] = nil
		end
	end

	return toDisconnect
end   

local function AttributeConnect(dataEntry, func, attributeKey)
	local uKey = tick()
	local playerKey = FluxClient:GetUserIdFromUID(dataEntry.UID)
	local entryUID = dataEntry.UID -- New level for the data entry's UID
	local eventData = storeFunctions[playerKey]

	if not eventData then
		storeFunctions[playerKey] = {}
	end

	if not storeFunctions[playerKey][entryUID] then
		storeFunctions[playerKey][entryUID] = {}
	end


	if not storeFunctions[playerKey][entryUID][FluxClient.connectionStates.attributeChanged..attributeKey] then
		storeFunctions[playerKey][entryUID][FluxClient.connectionStates.attributeChanged..attributeKey] = {}
	end

	storeFunctions[playerKey][entryUID][FluxClient.connectionStates.attributeChanged..attributeKey][uKey] = func

	local toDisconnect = {
		Connected = true
	}

	function toDisconnect:Disconnect()
		if self.Connected then
			self.Connected = false
			storeFunctions[playerKey][entryUID][FluxClient.connectionStates.attributeChanged..attributeKey][uKey] = nil
		end
	end

	return toDisconnect
end   

local entryLookup = {
	Name = true,
	Value = true,
	AbsoluteValue = true,
	ClassName = true,
	UID = true,
	AssignedStore = true,
	Parent = true,
	InstanceConnection = true,
	childrenData = true,
	attributes = true,
}

local translationTable = {
	["Changed"] = FluxClient.connectionStates.changed, 
	["ChildAdded"] = FluxClient.connectionStates.childAdded, 
	["Destroying"] = FluxClient.connectionStates.destroying, 
	["ChildRemoved"] = FluxClient.connectionStates.childRemoved, 
	["DescendantAdded"] = FluxClient.connectionStates.descendantAdded, 
	["DescendantRemoved"] = FluxClient.connectionStates.descendantRemoved, 
	["AttributeChanged"] = FluxClient.connectionStates.attributeChanged, 
}

local entryFunctions = {}

local metaProxy = {
	__index = function(dataEntry:ReadOnlyEntry, index)
		if index == "UID" or index == "parentId" or index == "level" then
			return rawget(dataEntry, index)
		end

		local level, uid = dataEntry.level, dataEntry.UID
		local userId, dataKey = FluxClient:GetUserIdFromUID(uid), FluxClient:GetDataKeyFromUID(uid)
		local referral = loadedStores[userId] and loadedStores[userId][dataKey] and loadedStores[userId][dataKey][level][uid]

		if DataEntryReadFunctions[index] then
			return function(...)
				return DataEntryReadFunctions[index](...)
			end
		elseif translationTable[index] then
			if index == "GetAttributeChangedSignal" then
				return function(attribute)
					local attributeChanged = {}
					function attributeChanged:Connect(func:(attributeValue:any, attributeName:string) -> RBXScriptConnection)
						return AttributeConnect(dataEntry, func, attribute)
					end

					function attributeChanged:Once(func:(attributeValue:any, attributeName:string) -> RBXScriptConnection)
						local disconnector:RBXScriptConnection

						disconnector = Connect(dataEntry, function(...)
							func(...)

							if disconnector then
								disconnector:Disconnect()
							end
						end, attribute)

						return disconnector
					end

					function attributeChanged:Wait(timeOut:number?)
						local stopYielding = false

						attributeChanged:Once(function(child)
							stopYielding = true
						end)

						local startTime = os.clock()

						repeat
							task.wait()
						until stopYielding or (timeOut and (os.clock() - startTime) >= timeOut)

						return dataEntry.attributes[attribute]
					end

					return attributeChanged
				end
			else
				local eventObj = {}
				local category = translationTable[index]

				if category == FluxClient.connectionStates.destroying then
					function eventObj:Connect(func:() -> RBXScriptConnection)
						local disconnector:RBXScriptConnection

						disconnector = Connect(dataEntry, function(...)
							func(...)

							if disconnector then
								disconnector:Disconnect()
							end
						end, FluxClient.connectionStates.destroying)

						return disconnector
					end

					function eventObj:Once(func:() -> RBXScriptConnection)
						return eventObj:Connect(func)
					end

					function eventObj:Wait(timeOut:number?)
						local stopYielding = false

						eventObj:Once(function()
							stopYielding = true
						end)

						local startTime = os.clock()

						repeat
							task.wait()
						until stopYielding or (timeOut and (os.clock() - startTime) >= timeOut)

						return true
					end

					return eventObj
				end

				function eventObj:Connect(func)
					return Connect(dataEntry, func, translationTable[index])
				end

				if category == FluxClient.connectionStates.childAdded or category == FluxClient.connectionStates.childRemoved then
					function eventObj:Once(func:(childEntry:{Name:string, Value:any, childrenData:{}, attributes:{}}) -> RBXScriptConnection)
						local disconnector:RBXScriptConnection

						disconnector = Connect(dataEntry, function(...)
							func(...)

							if disconnector then
								disconnector:Disconnect()
							end
						end, FluxClient.connectionStates.childRemoved)

						return disconnector
					end

					function eventObj:Wait(timeOut:number?)
						local stopYielding = nil

						eventObj:Once(function(child)
							stopYielding = child
						end)

						local startTime = os.clock()

						repeat
							task.wait()
						until stopYielding or (timeOut and (os.clock() - startTime) >= timeOut)

						return stopYielding
					end
				elseif category == FluxClient.connectionStates.descendantAdded or category == FluxClient.connectionStates.descendantRemoved then
					function eventObj:Once(func: (descendant: ReadOnlyEntry) -> RBXScriptConnection)
						local disconnector: RBXScriptConnection
						disconnector = Connect(dataEntry, function(...)
							func(...)
							if disconnector then
								disconnector:Disconnect()
							end
						end, category)
						return disconnector
					end

					function eventObj:Wait(timeOut: number?)
						local result = nil
						eventObj:Once(function(descendant)
							result = descendant
						end)

						local startTime = os.clock()
						repeat task.wait() until result or (timeOut and (os.clock() - startTime) >= timeOut)

						return result
					end
				else
					function eventObj:Once(func)
						local disconnector:RBXScriptConnection

						disconnector = Connect(dataEntry, function(...)
							func(...)

							if disconnector then
								disconnector:Disconnect()
							end
						end, translationTable[index])

						return disconnector
					end

					function eventObj:Wait(timeOut)
						local stopYielding = false

						eventObj:Once(function()
							stopYielding = true
						end)

						local startTime = os.clock()

						repeat
							task.wait()
						until stopYielding or (timeOut and (os.clock() - startTime) >= timeOut)

						return dataEntry.AbsoluteValue
					end
				end

				return eventObj
			end
		end

		if not referral then
			return nil
		end

		if entryLookup[index] and referral then
			if index == "Parent" then
				if not dataEntry.parentId or dataEntry.level == 1 then
					return FluxClient:GetPlayerFromUID(dataEntry.UID)
				else
					return loadedStores[userId][dataKey][dataEntry.level - 1][dataEntry.parentId]
				end
			elseif index == "Value" then
				return referral.AbsoluteValue
			else
				return referral[index]
			end
		end

		local secondReferral = loadedStores[userId][dataKey] and loadedStores[userId][dataKey][dataEntry.level + 1][dataEntry.UID]
		return secondReferral and secondReferral.childrenData[index]
	end,
}

function CreateProxy(uid, level, parentId, childrenData)
	if not uid then warn("Invalid Proxy Creation! No UID!") return end
	
	local proxy = {
		UID = uid,
		level = level,
		parentId = parentId,
		childrenData = childrenData
	}
	
	local userId = FluxClient:GetUserIdFromUID(uid)

	if not proxyData[userId] then
		proxyData[userId] = {}
	end

	proxyData[userId][uid] = proxy
	
	setmetatable(proxy, metaProxy)

	return proxy
end


export type BaseProperties = "Name"|"childrenData"|"attributes"|"UID"|"parentId"|"level"|"Value"|"Parent"
export type BaseEvents = "Changed" | "ChildAdded" | "ChildRemoved"|"GetAttributeChangedSignal"|"DescendantAdded"|"DescendantRemoved"|"Destroying"

function FluxClient:LoadStore(targetPlayer, targetStore, retrievalType: "Whitelist" | "Blacklist", eventRetrieval: {
	BaseEvents
	}, attributes:{string}?)
	-- Base properties

	FluxClient.RemoteLoad:FireServer(targetPlayer, targetStore, retrievalType, eventRetrieval, attributes)
end

local client = game.Players.LocalPlayer
function FluxClient:FindAncestorDataOnStore(playerUserId:number, storeName:string, ancestorName:string) : ReadOnlyEntry
	playerUserId = playerUserId or client.UserId
	
	local store = loadedStores[playerUserId] and loadedStores[playerUserId][storeName]
	
	if not store then return warn("Please load this store first!") end
	
	local ancestors, ancestor = store[1], nil
	for uid, entry in pairs(ancestors) do
		if entry.Name == ancestorName then
			ancestor = entry
			break
		end
	end
	
	if not ancestor then return warn("Ancestor not found!") end
	
	return CreateProxy(ancestor.UID, 1, nil, ancestor.childrenData)
end

function FluxClient:WaitAncestorDataOnStore(playerUserId:number, storeName:string, ancestorName:string) : ReadOnlyEntry
	playerUserId = playerUserId or client.UserId

	local store = loadedStores[playerUserId] and loadedStores[playerUserId][storeName]

	if not store then
		warn("Store is yielding, Please load the store first before using this function")
		
		repeat
			task.wait(0.02)
		until loadedStores[playerUserId] and loadedStores[playerUserId][storeName]
		
		store = loadedStores[playerUserId][storeName]
	end

	local ancestors, ancestor = store[1], nil
	for uid, entry in pairs(ancestors) do
		if entry.Name == ancestorName then
			ancestor = entry
			break
		end
	end

	if not ancestor then return warn("Ancestor not found!") end

	return proxyData[playerUserId] and proxyData[playerUserId][ancestor.UID] or CreateProxy(ancestor.UID, 1, nil, ancestor.childrenData)
end

function FluxClient:FindChildOfAncestor(playerUserId:number, storeName:string, ancestorName:string, childName:string) : ReadOnlyEntry
	local ancestor = FluxClient:FindAncestorDataOnStore(playerUserId, storeName, ancestorName)
	if not ancestor then return warn("Ancestor not found!") end

	local children = ancestor.childrenData
	for uid, entry in pairs(children) do
		if entry.Name == childName then
			return CreateProxy(entry.UID, 2, entry.parentId, entry.childrenData)
		end
	end

	return warn("Child not found!")
end

function FluxClient:WaitChildOfAncestor(playerUserId:number, storeName:string, ancestorName:string, childName:string) : ReadOnlyEntry
	local ancestor = FluxClient:WaitAncestorDataOnStore(playerUserId, storeName, ancestorName)
	if not ancestor then return warn("Ancestor not found!") end
	
	local child = ancestor:WaitForChild(childName)
	
	return child or warn("Child not found!")
end

function FluxClient:GetStore(storeName:string)
	local returnPlayer = {storeName = storeName}
	function returnPlayer:OfPlayer(player:Player|number|string)
		local returnAncestor = {}
		local id = player
		if typeof(player) == "Instance" then
			id = player.UserId
		elseif typeof(player) == "string" then
			id = game.Players:FindFirstChild(player) and game.Players:FindFirstChild(player).UserId
		end

		if not id then warn("Invalid Player!") end

		local data = loadedStores[id][returnPlayer.storeName]

		function returnAncestor:WithAncestor(ancestorName:string) : ReadOnlyEntry
			local returnChild = {}
			local level = data and data[1] 
			local ancestor 

			for id, item in pairs(level) do
				if item.Name == ancestorName then
					ancestor = item
					break
				end
			end

			local proxy = ancestor and proxyData[id] and proxyData[id][ancestor.UID]

			if not proxy and ancestor then
				proxy = CreateProxy(ancestor.UID, 1, nil, ancestor.childrenData)
			end

			return proxy
		end

		return returnAncestor
	end
	
	function returnPlayer:OfPlayerAndYield(player:Player|number|string)
		local returnAncestor = {}
		local id = player
		if typeof(player) == "Instance" then
			id = player.UserId
		elseif typeof(player) == "string" then
			id = game.Players:FindFirstChild(player) and game.Players:FindFirstChild(player).UserId
		end

		if not id then warn("Invalid Player!") end

		local data = loadedStores[id] and loadedStores[id][returnPlayer.storeName]
		
		if not data then
			repeat
				task.wait(0.02)
			until loadedStores[id] and loadedStores[id][returnPlayer.storeName] and loadedStores[id][returnPlayer.storeName][1]
		end
		
		return returnPlayer:OfPlayer(player)
	end

	return returnPlayer
end


function FluxClient:LoadAndGetStore(playerUserId:number, storeName:string, retrievalType: "Whitelist" | "Blacklist", eventRetrieval: {
	BaseEvents
	}, attributes:{string}?)
	if not loadedStores[playerUserId] then
		FluxClient:LoadStore(playerUserId, storeName, retrievalType or "Blacklist", eventRetrieval or {})
		
		repeat
			task.wait()
		until loadedStores[playerUserId] and loadedStores[playerUserId][storeName]
	end
	
	return loadedStores[playerUserId][storeName]
end

function FluxClient:UnloadCharacter(targetPlayer, targetStore)
	FluxClient.RemoteLoad:FireServer(targetPlayer, targetStore, nil, nil, nil, true)
	loadedStores[targetPlayer][targetStore] = nil
	proxyData[targetPlayer] = nil
end

function FluxClient.Init()
	FluxClient.RemoteTransmission.OnClientEvent:Connect(function(dataEntry, location, event, ...) --userId -> store 
		local sep = string.split(location, "^%")
		
		if not sep[4] then warn("invalid location: ", location) return end
		
		local userId = tonumber(sep[1])
		local storeName = sep[2]
		local entryLevel = tonumber(sep[3])
		local entryId = tostring(sep[4])
		local entry = loadedStores[userId] and loadedStores[userId][storeName] and loadedStores[userId][storeName][entryLevel] and loadedStores[userId][storeName][entryLevel][entryId]
		
		if entry then
			local packed = table.pack(...)
			
			if event == "Changed" then
				entry.Value = packed[1]
				entry.AbsoluteValue = packed[1]
			elseif event == "ChildAdded" then
				entry.childrenData[dataEntry.UID] = dataEntry.Name

				if not loadedStores[userId][storeName][entryLevel + 1] then
					loadedStores[userId][storeName][entryLevel + 1] = {}
				end

				loadedStores[userId][storeName][entryLevel + 1][dataEntry.UID] = dataEntry
			elseif event == "ChildRemoved" then
				entry.childrenData[dataEntry.UID] = nil
				loadedStores[userId][storeName][entryLevel + 1][dataEntry.UID] = nil
			elseif string.find(event, "AttributeChanged") then
				local attribute = string.split(event, "_")[2]
				
				if attribute then
					entry.attributes[attribute] = ...
				end
			end

			if dataEntry and typeof(dataEntry) == "table" then
				if event == FluxClient.connectionStates.changed then
					FireClientEvent(entry.UID, event, ...)
					return
				end
				
				if event ~= FluxClient.connectionStates.destroying and event ~= FluxClient.connectionStates.childRemoved and event ~= FluxClient.connectionStates.descendantRemoved then
					FireClientEvent(entry.UID, event, CreateProxy(dataEntry.UID, dataEntry.level, dataEntry.parentId, dataEntry.childrenData))
				else
					FireClientEvent(entry.UID, event, ...)
				end
			else
				FireClientEvent(entry.UID, event, ...)
			end
		end
	end)

	FluxClient.RemoteLoad.OnClientEvent:Connect(function(storeData, targetPlayer, targetDataStore, removed)
		local playerInstance = game.Players:GetPlayerByUserId(targetPlayer)
		if not playerInstance then 
			warn("Failed to update tracking store!") 
			return 
		end

		local store = loadedStores[targetPlayer] and loadedStores[targetPlayer][targetDataStore]

		if store and removed then
			loadedStores[targetPlayer][targetDataStore] = nil
			return
		end

		if not loadedStores[targetPlayer] then
			loadedStores[targetPlayer] = {}
		end

		loadedStores[targetPlayer][targetDataStore] = storeData
	end)
	
	FluxClient:LoadStore(game.Players.LocalPlayer.UserId, nil, "Blacklist", {"DescendantAdded", "DescendantRemoved"}, {})
	
	task.spawn(function() --slower clean up loop
		while true do
			task.wait(5)
			for targetId,stores in pairs(loadedStores) do
				local player = game.Players:GetPlayerByUserId(targetId)
				
				if not player then
					loadedStores[targetId] = nil
					proxyData[targetId] = nil
				end
			end
		
			for targetId, stores in pairs(storeFunctions) do --userid = {storename = {uid = func}}
				local player = game.Players:GetPlayerByUserId(targetId)
				
				if not player then
					storeFunctions[targetId] = nil
				end
			end
		end
	end)
end

return FluxClient