local DataFlux = {
	dataStoreNames = {
	}, --you can store all your datastorenames here for reference
	dataStores = {}, -- Table to hold data store configurations
	unloadable = {},
	DEBUG_PRINT_SAVE_DATA = false,
	TRANSLATION_RATE = 5,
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

local succesfulLoad = {}

local listenerCounter = 0
local function NextListenerKey()
	listenerCounter += 1
	return listenerCounter
end

local AUTO_SAVE_INTERVAL = 300 --better if no lower than 300 seconds

type className = "NumberValue"|"StringValue"|"BoolValue"|"CFrameValue"|"Vector3Value"
|"Color3Value"|"Folder"|"ObjectValue"|"ValueBase"|"Player"

export type BaseEntry = {
	Name: string, --
	Value: any, --
	AbsoluteValue: any, --
	ClassName: string, --
	UID: string, --
	AssignedStore:string, --
	Parent: DataEntry, --
	InstanceConnection:Instance?, --
	childrenData: {DataEntry}, --
	attributes: {[string]: any}, --
}

export type Changed = {
	Connect: (self: Changed, func: (NewValue: any) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type ChildAdded = { --
	Connect: (self: ChildAdded, func: (Child: DataEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type ChildRemoved = { --
	Connect: (self: ChildRemoved, func: (Child: DataEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type DescendantAdded = {
	Connect: (self: DescendantAdded, func: (Descendant: DataEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type DescendantRemoved = {
	Connect: (self: DescendantRemoved, func: (Descendant: DataEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type Destroying = { --
	Connect: (self: Destroying, func: (Destroyed: DataEntry) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
}

export type ReadOnlyEntry =  {
	GetChildren: (self: DataEntry) -> {DataEntry}, --
	GetDescendants: (self: DataEntry) -> {DataEntry},  --
	FindFirstChild: (self: DataEntry, ChildName: string, Recursive: boolean?) -> DataEntry?, --
	FindFirstChildOfClass: (self: DataEntry, ClassName: className, Recursive: boolean?) -> DataEntry?, -- 
	FindFirstChildWhichIsA: (self: DataEntry, ClassName: className, Recursive: boolean?) -> DataEntry?, -- 
	FindFirstAncestor: (self: DataEntry, AncestorName: string) -> DataEntry?, --
	FindFirstAncestorOfClass: (self: DataEntry, ClassName: className) -> DataEntry?,--
	FindFirstAncestorWhichIsA: (self: DataEntry, ClassName: className) -> DataEntry?,--
	FindFirstDescendant: (self: DataEntry, DescendantName: string) -> DataEntry?,--
	WaitForChild: (self: DataEntry, ChildName:string, TimeOut:number?) -> DataEntry?,--
	GetAttribute: (self: DataEntry, AttributeName:string) -> any, --
	GetAttributes: (self: DataEntry) -> {[string]:any},  --
	GetAttributeChangedSignal: (self: DataEntry, AttributeName:string) -> {
		Connect: (self: Changed, func: (NewValue: any) -> ()) -> RBXScriptConnection, --besides :Disconnect it also has .Connected  boolean
	},
	IsA: (self: DataEntry, ClassName: className) -> boolean, --
	IsDescendantOf: (self: DataEntry, AncestorDataEntry:DataEntry) -> boolean,

	Changed:Changed,
	ChildAdded:ChildAdded,
	ChildRemoved:ChildRemoved,
	DescendantAdded:DescendantAdded,
	DescendantRemoved:DescendantRemoved,
	Destroying:Destroying,
} & BaseEntry

export type DataEntry = ReadOnlyEntry & {
	functionConnections:{[string]:{[string]:(...any)->any}}, --
	Destroy: (self: DataEntry) -> (), --
	ClearAllChildren: (self: DataEntry) -> (),--
	SetAttribute: (self: DataEntry, AttributeName:string, Value:any) -> (), --
	AddChild: (self: DataEntry, ChildName:string, ChildValue:any, ChildClass:className) -> DataEntry, --
	RemoveChild: (self: DataEntry, ChildName:string) -> (), --
	[string]: DataEntry,
}

local clientLoadedStores = { --playerid -> storeName

}

local cachedClients = {

}

local dataRecords = {}

local playerData:{
	[number]:{
		[string]:{
			DataEntry
		}
	}
} = {

}

local proxyData : {
	[number]:{
		[string]:{
			DataEntry
		}
	}	
} = {}

local eventFunctionData:{
	[number]:{
		[string]:() -> ()
	}
} = {}

local function GetRecord(userId, dataKey, level, uid)
	local userStore = playerData[userId]
	local store = userStore and userStore[dataKey]
	local levelTable = store and store[level]
	return levelTable and levelTable[uid]
end

local function GetProxy(userId, uid)
	local userProxies = proxyData[userId]
	return userProxies and userProxies[uid]
end

local function HasLeft(player)
	return player.Parent == nil or playerData[player.UserId] == nil
end

local function DeadConnection()
	return {
		Connected = false,
		Disconnect = function() end,
	}
end

local FluxClient = require(game:GetService("ReplicatedStorage").FluxClient)

local function SafeFireClient(remote, player, ...)
	if not remote or not player or player.Parent == nil then return end
	pcall(remote.FireClient, remote, player, ...)
end

local dataStoreService = game:GetService("DataStoreService") -- Get the DataStoreService
local profileCatalyst = require(script.ProfileCatalyst)

profileCatalyst:SetAutosaveInterval(AUTO_SAVE_INTERVAL)

local function IsSilentStore(dataKey)
	local store = dataKey and DataFlux.dataStores[dataKey]
	return store ~= nil and store.silent == true
end

local HttpService = game:GetService("HttpService")
local SERVER_ID = "S" .. HttpService:GenerateGUID(false):sub(1, 8) -- Unique per server
local last_ns = 0
local counter = 0

local function generateHyperUniqueID(source: (Player|{})?, dataKey: string?)
	local ns = os.clock() * 1e9  -- Nanoseconds
	counter = (ns == last_ns) and (counter + 1) or 0
	last_ns = ns

	-- Determine prefix (Player UserId, existing UID, or SERVER_ID)
	local prefix
	if typeof(source) == "Instance" and source:IsA("Player") then
		prefix = tostring(source.UserId)
	elseif type(source) == "table" and source.UID then
		if not dataKey then dataKey = DataFlux:GetDataKeyFromUID(source.UID) end
		prefix = source.UID:match("^UID_(%d+)") or SERVER_ID
	else
		prefix = SERVER_ID
	end

	-- Include dataKey if provided (e.g., "MainData", "Inventory")
	local dataKeyPart = dataKey and ("_" .. dataKey) or ""

	return string.format("UID_%s%s_%d_%d", prefix, dataKeyPart, ns, counter)
end

-- Function to extract Player from UID (if possible)
function DataFlux:GetPlayerFromUID(uid: string)
	-- Extract userId from UID (format: "UID_<userId>_<timestamp>_<counter>")
	local userIdStr = uid:match("^UID_(%d+)_") -- Matches "UID_123456_..."

	if userIdStr then
		local userId = tonumber(userIdStr)
		if userId then
			-- Check if player is still in-game
			return game:GetService("Players"):GetPlayerByUserId(userId)
		end
	end

	-- Return nil if:
	-- 1. UID has no userId (server-generated)
	-- 2. Player left the game
	return nil
end

function DataFlux:GetUserIdFromUID(uid: string)
	local userIdStr = uid:match("^UID_(%d+)_") -- Matches "UID_123456_..."

	if userIdStr then
		local userId = tonumber(userIdStr)

		return userId
	end
	return nil
end

function DataFlux:FireConnections(state:string, dataEntry:DataEntry)
	if IsSilentStore(DataFlux:GetDataKeyFromUID(dataEntry.UID)) then return end

	local playerKey = DataFlux:GetUserIdFromUID(dataEntry.UID)
	local connections = eventFunctionData[playerKey] and eventFunctionData[playerKey][dataEntry.UID] and eventFunctionData[playerKey][dataEntry.UID][state]
	if connections then
		for key,func in pairs(connections) do
			task.spawn(function()
				func(dataEntry.AbsoluteValue)
			end)
		end
	end
end

local function TranslateValue(instance:Instance) --ValueBase -> Array
	local value

	if typeof(instance) == "Instance" then
		if instance:IsA("CFrameValue") then
			local X,Y,Z = instance.Value:ToEulerAnglesXYZ()
			value = {
				["X Position"] = instance.Value.Position.X,
				["Y Position"] = instance.Value.Position.Y,
				["Z Position"] = instance.Value.Position.Z,
				["X Rotation"] = math.deg(X),
				["Y Rotation"] = math.deg(Y),
				["Z Rotation"] = math.deg(Z)
			}
		elseif instance:IsA("Vector3Value") then
			value = {
				["X Position"] = instance.Value.X,
				["Y Position"] = instance.Value.Y,
				["Z Position"] = instance.Value.Z,
			}
		elseif instance:IsA("Color3Value") then
			value = {
				R = instance.Value.R,
				G = instance.Value.G,
				B = instance.Value.B,
			}
		elseif instance:IsA("ValueBase") then  -- As long as it's a value-type instance
			value = instance.Value  -- Directly save value.
		end
	else
		value = instance.Value or instance.AbsoluteValue

		if typeof(value) == "Vector3" then
			value = {
				["X Position"] = instance.Value.X,
				["Y Position"] = instance.Value.Y,
				["Z Position"] = instance.Value.Z,
			}
		elseif typeof(value) == "CFrame" then
			local X,Y,Z = instance.Value:ToEulerAnglesXYZ()
			value = {
				["X Position"] = instance.Value.Position.X,
				["Y Position"] = instance.Value.Position.Y,
				["Z Position"] = instance.Value.Position.Z,
				["X Rotation"] = math.deg(X),
				["Y Rotation"] = math.deg(Y),
				["Z Rotation"] = math.deg(Z)
			}
		elseif typeof(value) == "Color3Value" then
			value = {
				R = instance.Value.R,
				G = instance.Value.G,
				B = instance.Value.B,
			}
		end
	end

	return value
end

local function SerializeEntry(dataEntry: DataEntry, dontSerialize)
	local newValue = dontSerialize and dataEntry.Value

	if not dontSerialize then
		if typeof(dataEntry.Value) == "Instance" then
			newValue = nil
		else
			newValue = TranslateValue(dataEntry.InstanceConnection or dataEntry)
		end
	end

	local entryData = {
		Value = newValue,
		ClassName = dataEntry.ClassName,
	}

	-- Serialize attributes
	for attrName, attrValue in pairs(dataEntry.attributes) do
		if type(attrName) == "string" then
			if not entryData["attributes"] then
				entryData["attributes"] = {}
			end

			entryData.attributes[attrName] = attrValue
		end
	end

	return entryData
end

local function SerializeData(dataSet: {DataEntry}, dontSerialize)
	local serializedData = {
		previousChildren = {}
	}

	local level = #dataSet
	for currentLevel = level, 1, -1 do
		if not dataSet[currentLevel] then
			break
		end

		local levelEntries = dataSet[currentLevel]

		if currentLevel == #dataSet and currentLevel ~= 1 then
			for uid, dataEntry in pairs(levelEntries) do
				if not serializedData.previousChildren[dataEntry.parentId] then
					serializedData.previousChildren[dataEntry.parentId] = {}
				end

				serializedData.previousChildren[dataEntry.parentId][dataEntry.Name] = SerializeEntry(dataEntry, dontSerialize)
			end
		elseif currentLevel ~= 1 then
			for uid, dataEntry in pairs(levelEntries) do
				local childrenData = serializedData.previousChildren[dataEntry.UID]

				if childrenData then
					local base = {}
					for i, child in pairs(childrenData) do
						base[i] = child
					end

					if not next(base) then
						base = nil
					end

					childrenData = base
					serializedData.previousChildren[dataEntry.UID] = nil
				end

				local serialized = SerializeEntry(dataEntry, dontSerialize)
				serialized.childrenData = childrenData

				if not serializedData.previousChildren[dataEntry.parentId] then
					serializedData.previousChildren[dataEntry.parentId] = {}
				end

				serializedData.previousChildren[dataEntry.parentId][dataEntry.Name] = serialized
			end
		else
			for uid, dataEntry in pairs(levelEntries) do
				local childrenData = serializedData.previousChildren[dataEntry.UID]

				if childrenData then
					local base = {}
					for i, child in pairs(childrenData) do
						base[i] = child
					end

					if not next(base) then
						base = nil
					end

					childrenData = base

					serializedData.previousChildren[dataEntry.UID] = nil
				end

				local serialized = SerializeEntry(dataEntry, dontSerialize)
				serialized.childrenData = childrenData

				serializedData[dataEntry.Name] = serialized
			end
		end
	end

	serializedData["previousChildren"] = nil
	return serializedData
end

-- Prefix used for attribute events sent to clients: "AttributeChanged_<attributeName>"
local ATTR_EVENT_PREFIX = DataFlux.connectionStates.attributeChanged .. "_"

local function UpdateToClient(dataEntry:{}, event, ...)
	local args = table.pack(...)
	local player = DataFlux:GetPlayerFromUID(dataEntry.UID) 

	if not player then return end

	local userId = player.UserId
	local dataKey = DataFlux:GetDataKeyFromUID(dataEntry.UID)

	if IsSilentStore(dataKey) then return end

	-- Loop through all clients that loaded this userId and dataKey
	local clients = cachedClients[userId] and cachedClients[userId][dataKey]
	if clients then
		for i, clientInfo in pairs(clients) do
			local clientPlayer = game.Players:GetPlayerByUserId(i)
			local retrievalType = clientInfo.retrievalType
			local retrievalEvents = clientInfo.retrievalEvents
			local attributes = clientInfo.attributes

			local isAttrEvent = type(event) == "string" and event:sub(1, #ATTR_EVENT_PREFIX) == ATTR_EVENT_PREFIX
			local valid = false

			if isAttrEvent then
				-- everything after the prefix, so attribute names containing "_" survive
				local attrName = event:sub(#ATTR_EVENT_PREFIX + 1)

				-- the client may list the event under either name
				local listed = retrievalEvents[DataFlux.connectionStates.attributeChanged]
					or retrievalEvents["AttributeChangedSignal"]
					or retrievalEvents[event]

				if retrievalType == "Whitelist" then
					valid = (listed and attributes[attrName]) and true or false
				elseif retrievalType == "Blacklist" then
					valid = (not listed) and (not attributes[attrName])
				end
			else
				if retrievalType == "Whitelist" and retrievalEvents[event] then
					valid = true
				elseif retrievalType == "Blacklist" and not retrievalEvents[event] then
					valid = true
				end
			end

			if clientPlayer and valid then
				local location = table.concat({userId, dataKey, dataEntry.level, dataEntry.UID}, "^%") -- number, string, number, number
				SafeFireClient(FluxClient.RemoteTransmission, clientPlayer, dataEntry, location, event, unpack(args))
			end
		end
	end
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

local function Fire(functions, args)
	if args then
		args = args and typeof(args) == "table" and args or {args}
	else
		args = {}
	end

	if functions then
		for keyString, func:(...any)->() in pairs(functions) do
			task.spawn(function()
				func(unpack(args))
			end)
		end
	end
end

local function FireOnCategory(dataEntry, category:string, args:DataEntry|any?, newDataEntry)
	local entryId = newDataEntry and newDataEntry.UID or dataEntry.UID
	if IsSilentStore(DataFlux:GetDataKeyFromUID(entryId)) then return end

	task.spawn(function()
		local entryId = newDataEntry and newDataEntry.UID or dataEntry.UID
		local playerKey = DataFlux:GetUserIdFromUID(entryId)
		local level1 = eventFunctionData[playerKey] and eventFunctionData[playerKey][entryId]
		local functions = level1 and level1[category]

		if category ~= DataFlux.connectionStates.destroying then
			Fire(functions, args)
		elseif args and args[1] and args[1].UID then
			Fire(functions, {})
		end
	end)
end

local function FireOnAttribute(dataEntry, attribute:string, args:{any}?)
	if IsSilentStore(DataFlux:GetDataKeyFromUID(dataEntry.UID)) then return end

	task.spawn(function()
		local playerKey = DataFlux:GetUserIdFromUID(dataEntry.UID)
		local level1 = eventFunctionData[playerKey] and eventFunctionData[playerKey][dataEntry.UID]
		local level2 = level1 and level1[DataFlux.connectionStates.attributeChanged]

		if not level2 then return end

		-- Listeners made through entry:GetAttributeChangedSignal(name):Connect(...)
		-- are stored per attribute name: level2[attributeName][uKey] = func
		local functions = level2[attribute]
		if type(functions) == "table" then
			Fire(functions, args)
		end

		-- Listeners made through entry.AttributeChanged:Connect(...)
		-- are stored directly: level2[uKey] = func  (receives the attribute name, like Roblox)
		for key, func in pairs(level2) do
			if type(func) == "function" then
				task.spawn(func, attribute)
			end
		end
	end)
end

local DataEntryFunctions = {
	SetAttribute = function(dataEntry, AttributeName:string, Value:any)
		local attributes = dataEntry.attributes
		if not attributes then return end

		local lastValue = attributes[AttributeName]
		attributes[AttributeName] = Value

		local instance = dataEntry.InstanceConnection
		if instance then
			instance:SetAttribute(AttributeName, Value)
		end

		if lastValue ~= Value then
			UpdateToClient(dataEntry, DataFlux.connectionStates.attributeChanged.."_"..AttributeName, Value)
		end

		FireOnAttribute(dataEntry, AttributeName, {Value, AttributeName})

		return Value
	end,
	Destroy = function(dataEntry)
		local parent = dataEntry.Parent
		local isAncestor = typeof(parent) == "Instance" 

		if not parent then return end

		if dataEntry.InstanceConnection then
			dataEntry.InstanceConnection:Destroy()
			dataEntry.InstanceConnection = nil
		end

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
		if isAncestor then
			FireOnCategory(dataEntry, DataFlux.connectionStates.destroying, dataEntry)
			UpdateToClient(dataEntry, DataFlux.connectionStates.destroying, dataEntry)

			local userProxies = proxyData[playerKey]
			if userProxies then
				userProxies[dataEntry.UID] = nil
			end

			local store = playerData[playerKey] and playerData[playerKey][dataKey]
			if store and store[1] then
				store[1][dataEntry.UID] = nil
			end
		else
			parent:RemoveChild(dataEntry.UID) -- Will fire all proper events
		end
	end,
	AddChild = function(dataEntry, childName:string, childValue:any, className:string)
		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
		local userStore = playerData[playerKey]
		local store = userStore and userStore[dataKey]
		if not store then return nil end

		local parentRecord = store[dataEntry.level] and store[dataEntry.level][dataEntry.UID]
		if not parentRecord then return nil end

		childName = tostring(childName)
		local childId = generateHyperUniqueID(dataEntry)
		local newChild:DataEntry = {
			Name = childName,
			AbsoluteValue = childValue,
			ClassName = className,
			level = dataEntry.level + 1,
			parentId = dataEntry.UID,
			attributes = {},
			childrenData = {},
			functionConnections = {
				[DataFlux.connectionStates.changed] = {},
				[DataFlux.connectionStates.childAdded] = {},
				[DataFlux.connectionStates.childRemoved] = {},
				[DataFlux.connectionStates.descendantAdded] = {},
				[DataFlux.connectionStates.descendantRemoved] = {},
				[DataFlux.connectionStates.destroying] = {},
				[DataFlux.connectionStates.attributeChanged] = {},
			},
			UID = childId,
			AssignedStore = dataEntry.AssignedStore,
		}

		if rawget(dataEntry, "childrenData") then
			rawget(dataEntry, "childrenData")[newChild.UID] = childName
		else
			rawset(dataEntry, "childrenData", {[newChild.UID] = childName})
		end

		if not parentRecord.childrenData then
			parentRecord.childrenData = {}
		end

		parentRecord.childrenData[childId] = childName

		if not store[newChild.level] then
			store[newChild.level] = {}
		end

		store[newChild.level][childId] = newChild

		local instance:Instance = dataEntry.InstanceConnection

		if instance then
			local ok, err = pcall(function()
				local new:Instance = Instance.new(className)
				new.Name = childName
				if new:IsA("ValueBase") then
					new.Value = childValue
				end
				new.Parent = instance
				newChild.InstanceConnection = new
				newChild = ApplyDataEntryProperties(newChild)
			end)
			if not ok then
				warn("DataFlux:AddChild failed to create instance for", childName, err)
			end
		end

		UpdateToClient(dataEntry, DataFlux.connectionStates.childAdded, newChild)

		FireOnCategory(dataEntry, DataFlux.connectionStates.childAdded, newChild)

		if newChild.level > 2 then
			local parentKey = dataEntry.parentId
			for i=newChild.level-2, 1, -1 do
				local ancestor = store[i] and store[i][parentKey]
				if not ancestor then break end

				FireOnCategory(dataEntry, DataFlux.connectionStates.descendantAdded, {newChild}, ancestor)
				UpdateToClient(ancestor, DataFlux.connectionStates.descendantAdded, newChild)

				if ancestor.parentId then
					parentKey = ancestor.parentId
				else
					break
				end
			end
		end

		return CreateProxy(playerKey, newChild.UID, newChild.level, dataEntry.UID, {})
	end,
	RemoveChild = function(dataEntry, childId: string)
		local childEntry = dataEntry.childrenData and dataEntry.childrenData[childId]
		if not childEntry then warn("Failed removal") return nil end

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(childId), DataFlux:GetDataKeyFromUID(childId)
		local store = playerData[playerKey] and playerData[playerKey][dataKey]
		if not store then return nil end

		childEntry = store[dataEntry.level+1] and store[dataEntry.level+1][childId]
		if not childEntry then return nil end

		local parameterReturn = table.clone(childEntry)

		local descendantFired = false
		if dataEntry.level > 1 then
			local parentKey = dataEntry.parentId
			for i=dataEntry.level-1, 1, -1 do
				local ancestor = store[i] and store[i][parentKey]
				if not ancestor then break end

				UpdateToClient(ancestor, DataFlux.connectionStates.childRemoved, parameterReturn)
				FireOnCategory(dataEntry, DataFlux.connectionStates.descendantRemoved, {parameterReturn}, ancestor)
				descendantFired = true

				if ancestor.parentId then
					parentKey = ancestor.parentId
				else
					break
				end
			end
		end

		FireOnCategory(dataEntry, DataFlux.connectionStates.childRemoved, {parameterReturn})
		FireOnCategory(dataEntry, DataFlux.connectionStates.destroying, {childEntry}, childEntry)

		UpdateToClient(dataEntry, DataFlux.connectionStates.childRemoved, parameterReturn)
		UpdateToClient(childEntry, DataFlux.connectionStates.destroying, parameterReturn)

		local instance = childEntry.InstanceConnection
		if instance then
			instance:Destroy()
			childEntry.InstanceConnection = nil
		end

		if store[dataEntry.level+1] then
			store[dataEntry.level+1][childId] = nil
		end

		local userProxies = proxyData[playerKey]
		if userProxies then
			userProxies[childId] = nil
		end

		return parameterReturn
	end,
	ClearAllChildren = function(dataEntry:DataEntry, userId)
		for _, entry:DataEntry in pairs(dataEntry:GetChildren(userId)) do
			entry:Destroy()
		end
	end,
}

local DataEntryReadFunctions = {
	GetAttribute = function(dataEntry, AttributeName:string)
		local attributes = dataEntry.attributes
		return attributes and attributes[AttributeName]
	end,
	GetDescendants = function(dataEntry)
		local descendants = {}

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
		local userStore = playerData[playerKey]
		local userProxies = proxyData[playerKey]
		if not userStore or not userProxies or not userStore[dataKey] then
			return descendants
		end

		local function recurse(array, level, parentId)
			for id, name in pairs(array) do
				local entry = userProxies[id]
				local levelTable = userStore[dataKey][level + 1]
				local existingData = levelTable and levelTable[id]

				if not entry and existingData then
					entry = CreateProxy(
						playerKey, id, level + 1, parentId, rawget(existingData, "childrenData")
					)
				end

				if entry then
					descendants[id] = entry

					local entryChildren = rawget(entry, "childrenData")
					if entryChildren and next(entryChildren) then
						recurse(entryChildren, entry.level, entry.UID)
					end
				end
			end
		end

		local initialChildren = rawget(dataEntry, "childrenData") -- {id = name}

		if initialChildren then
			recurse(initialChildren, dataEntry.level, dataEntry.UID)
		end

		return descendants
	end,
	FindFirstChild = function(dataEntry, childName: string, recursive: boolean?): DataEntry?
		-- Check immediate children first
		local children = rawget(dataEntry, "childrenData")
		if not children then return nil end

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
		for uid, name in pairs(children) do
			if name == childName then
				local existingData = GetRecord(playerKey, dataKey, dataEntry.level + 1, uid)
				local found = GetProxy(playerKey, uid) or existingData and CreateProxy(playerKey, uid, dataEntry.level + 1, dataEntry.UID, existingData.childrenData)
				if found then
					return found
				end
			end
		end

		if recursive then
			local descendants = dataEntry:GetDescendants()
			for uid, entry:DataEntry in pairs(descendants) do
				if entry.Name == childName then
					return GetProxy(playerKey, uid)
				end
			end
		end

		return nil
	end,
	FindFirstChildOfClass = function(dataEntry, className: className, recursive: boolean?): DataEntry?
		-- Immediate children first
		local children = rawget(dataEntry, "childrenData")
		if not children then return nil end

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)

		for uid, childName in pairs(children) do
			local existingData = GetRecord(playerKey, dataKey, dataEntry.level + 1, uid)
			if existingData and existingData.ClassName == className then
				return GetProxy(playerKey, uid) or CreateProxy(playerKey, uid, dataEntry.level + 1, dataEntry.UID, existingData.childrenData)
			end
		end

		if recursive then
			local descendants = dataEntry:GetDescendants()
			for uid, entry:DataEntry in pairs(descendants) do
				if entry.ClassName == className then
					return entry
				end
			end
		end

		return nil
	end,
	FindFirstDescendant = function(dataEntry, descendantName: string): DataEntry?
		-- Just an alias for recursive FindFirstChild
		return dataEntry:FindFirstChild(descendantName, true)
	end,
	FindFirstAncestor = function(dataEntry, ancestorName: string): DataEntry?
		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(parent)
			if not parent or typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.Name == ancestorName then
				local existingData = GetRecord(playerKey, dataKey, parent.level, parent.UID)
				return GetProxy(playerKey, parent.UID) or existingData and CreateProxy(playerKey, parent.UID, parent.level, parent.parentId, existingData.childrenData)
			elseif newParent then
				local existingData = GetRecord(playerKey, dataKey, parent.level - 1, newParent)
				if not existingData then return end

				return recurse(GetProxy(playerKey, newParent) or CreateProxy(playerKey, newParent, parent.level - 1, existingData.parentId, existingData.childrenData))
			end
		end

		return recurse(dataEntry.Parent)
	end,
	IsDescendantOf = function(dataEntry, ancestor: DataEntry): boolean
		if not ancestor then return false end

		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(parent)
			if not parent or typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.UID == ancestor.UID then
				return true
			elseif newParent then
				local existingData = GetRecord(playerKey, dataKey, parent.level - 1, newParent)
				if not existingData then return end

				return recurse(GetProxy(playerKey, newParent) or CreateProxy(playerKey, newParent, parent.level - 1, existingData.parentId, existingData.childrenData))
			end
		end

		return recurse(dataEntry.Parent) or false
	end,
	FindFirstAncestorOfClass = function(dataEntry, className: string): DataEntry?
		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)

		local function recurse(parent)
			if not parent or typeof(parent) == "Instance" then return end

			local newParent = parent.parentId

			if parent.ClassName == className then
				local existingData = GetRecord(playerKey, dataKey, parent.level, parent.UID)
				return GetProxy(playerKey, parent.UID) or existingData and CreateProxy(playerKey, parent.UID, parent.level, parent.parentId, existingData.childrenData)
			elseif newParent then
				local existingData = GetRecord(playerKey, dataKey, parent.level - 1, newParent)
				if not existingData then return end

				return recurse(GetProxy(playerKey, newParent) or CreateProxy(playerKey, newParent, parent.level - 1, existingData.parentId, existingData.childrenData))
			end
		end

		return recurse(dataEntry.Parent) 
	end,
	FindFirstChildWhichIsA = function(dataEntry, className:className, recurse:boolean?)
		return dataEntry:FindFirstChildOfClass(className, recurse)
	end,
	FindFirstAncestorWhichIsA = function(dataEntry, className:className)
		return dataEntry:FindFirstAncestorOfClass(className)
	end,
	WaitForChild = function(dataEntry, childName: string, timeout: number?): DataEntry?
		local startTime = os.clock()
		local lastWarningTime = startTime
		local isInfiniteWait = timeout == nil
		local playerKey = DataFlux:GetUserIdFromUID(dataEntry.UID)

		while true do
			-- Check for child first
			local child = dataEntry:FindFirstChild(childName)
			if child then
				return child
			end

			if not playerData[playerKey] then
				return nil
			end

			-- Handle timeout case
			if not isInfiniteWait and (os.clock() - startTime >= timeout) then
				return nil
			end

			-- Show periodic warning for infinite waits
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
	GetChildren = function(dataEntry, userid)
		local player = DataFlux:GetPlayerFromUID(dataEntry.UID)
		local playerKey = player and player.UserId or userid
		local userProxies = proxyData[playerKey]

		local children = {}
		if not userProxies then return children end

		for i,v in pairs(dataEntry.childrenData or {}) do
			local proxy = userProxies[i]
			if proxy then
				table.insert(children, proxy)
			end
		end

		return children
	end,
	GetFullPath = function(dataEntry)
		local playerKey, dataKey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
		if not playerData[playerKey] then return nil end

		local pathParts = {dataEntry.Name}
		local currentLevel = dataEntry.level
		local parentId = dataEntry.parentId

		-- Traverse up via parentId
		while currentLevel > 1 do
			local parentEntry = GetRecord(playerKey, dataKey, currentLevel-1, parentId)
			if not parentEntry then break end

			table.insert(pathParts, 1, parentEntry.Name)
			parentId = parentEntry.parentId
			currentLevel -= 1
		end

		return table.concat(pathParts, "/")
	end,
	GetAttributes = function(dataEntry)
		return dataEntry.attributes or {}
	end,
	IsA = function(dataEntry, ClassName:className)
		return dataEntry.ClassName == ClassName
	end,


}

function DataFlux:GetDataKeyFromUID(uid: string)
	-- Pattern: "UID_<userId or serverId>_<dataKey>_<timestamp>_<counter>"
	return uid:match("^UID_[^_]+_(.-)_%d+_%d+$")
end


local function Connect(dataEntry, func, category)
	local uKey = NextListenerKey()
	local playerKey = DataFlux:GetUserIdFromUID(dataEntry.UID)
	local entryUID = dataEntry.UID

	if not playerKey or not playerData[playerKey] then
		return DeadConnection()
	end

	local eventData = eventFunctionData[playerKey]

	if not eventData then
		eventFunctionData[playerKey] = {}
	end

	if not eventFunctionData[playerKey][entryUID] then
		eventFunctionData[playerKey][entryUID] = {}
	end

	if not eventFunctionData[playerKey][entryUID][category] then
		eventFunctionData[playerKey][entryUID][category] = {}
	end

	eventFunctionData[playerKey][entryUID][category][uKey] = func

	local toDisconnect = {
		Connected = true
	}

	function toDisconnect:Disconnect()
		if self.Connected then
			self.Connected = false

			local playerEvents = eventFunctionData[playerKey]
			local entryEvents = playerEvents and playerEvents[entryUID]
			local categoryEvents = entryEvents and entryEvents[category]
			if categoryEvents then
				categoryEvents[uKey] = nil
			end
		end
	end

	return toDisconnect
end   

local function AttributeConnect(dataEntry, func, attributeKey)
	local uKey = NextListenerKey()
	local playerKey = DataFlux:GetUserIdFromUID(dataEntry.UID)
	local entryUID = dataEntry.UID -- New level for the data entry's UID

	if not playerKey or not playerData[playerKey] then
		return DeadConnection()
	end

	local eventData = eventFunctionData[playerKey]

	if not eventData then
		eventFunctionData[playerKey] = {}
	end

	if not eventFunctionData[playerKey][entryUID] then
		eventFunctionData[playerKey][entryUID] = {}
	end

	if not eventFunctionData[playerKey][entryUID][DataFlux.connectionStates.attributeChanged] then
		eventFunctionData[playerKey][entryUID][DataFlux.connectionStates.attributeChanged] = {}
	end

	if not eventFunctionData[playerKey][entryUID][DataFlux.connectionStates.attributeChanged][attributeKey] then
		eventFunctionData[playerKey][entryUID][DataFlux.connectionStates.attributeChanged][attributeKey] = {}
	end

	eventFunctionData[playerKey][entryUID][DataFlux.connectionStates.attributeChanged][attributeKey][uKey] = func

	local toDisconnect = {
		Connected = true
	}

	function toDisconnect:Disconnect()
		if self.Connected then
			self.Connected = false

			local playerEvents = eventFunctionData[playerKey]
			local entryEvents = playerEvents and playerEvents[entryUID]
			local attributeEvents = entryEvents and entryEvents[DataFlux.connectionStates.attributeChanged]
			local keyEvents = attributeEvents and attributeEvents[attributeKey]
			if keyEvents then
				keyEvents[uKey] = nil
			end
		end
	end

	return toDisconnect
end   

local translationTable = {
	["Changed"] = DataFlux.connectionStates.changed, 
	["ChildAdded"] = DataFlux.connectionStates.childAdded, 
	["Destroying"] = DataFlux.connectionStates.destroying, 
	["ChildRemoved"] = DataFlux.connectionStates.childRemoved, 
	["DescendantAdded"] = DataFlux.connectionStates.descendantAdded, 
	["DescendantRemoved"] = DataFlux.connectionStates.descendantRemoved, 
	["AttributeChanged"] = DataFlux.connectionStates.attributeChanged, 
}

local dataEntryMetaTable = {
	__index = function(dataEntry:DataEntry, index)
		if index == "UID" or index == "parentId" or index == "level" then
			return rawget(dataEntry, index)
		end

		local level, uid = dataEntry.level, dataEntry.UID
		local userId, dataKey = DataFlux:GetUserIdFromUID(uid), DataFlux:GetDataKeyFromUID(uid)
		local referral = GetRecord(userId, dataKey, level, uid)

		if DataEntryReadFunctions[index] then
			return function(...)
				return DataEntryReadFunctions[index](...)
			end
		elseif DataEntryFunctions[index] then
			return function(...)
				return DataEntryFunctions[index](...)
			end
		elseif index == "GetAttributeChangedSignal" then
			return function(_, attribute)
				local attributeChanged = {}
				function attributeChanged:Connect(func:(attributeValue:any, attributeName:string) -> ())
					return AttributeConnect(dataEntry, func, attribute)
				end

				function attributeChanged:Once(func:(attributeValue:any, attributeName:string) -> ())
					local disconnector

					disconnector = AttributeConnect(dataEntry, function(...)
						if disconnector then
							disconnector:Disconnect()
						end

						func(...)
					end, attribute)

					return disconnector
				end

				function attributeChanged:Wait(timeOut:number?)
					local stopYielding = false

					attributeChanged:Once(function()
						stopYielding = true
					end)

					local startTime = os.clock()

					repeat
						task.wait()
					until stopYielding or (timeOut and (os.clock() - startTime) >= timeOut)

					local attributes = dataEntry.attributes
					return attributes and attributes[attribute]
				end

				return attributeChanged
			end
		elseif translationTable[index] then
			local eventObj = {}
			local category = translationTable[index]

			if category == DataFlux.connectionStates.destroying then
				function eventObj:Connect(func:() -> RBXScriptConnection)
					local disconnector:RBXScriptConnection

					disconnector = Connect(dataEntry, function(...)
						func(...)

						if disconnector then
							disconnector:Disconnect()
						end
					end, DataFlux.connectionStates.destroying)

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

			if category == DataFlux.connectionStates.childAdded or category == DataFlux.connectionStates.childRemoved then
				function eventObj:Once(func:(childEntry:{Name:string, Value:any, childrenData:{}, attributes:{}}) -> RBXScriptConnection)
					local disconnector:RBXScriptConnection

					disconnector = Connect(dataEntry, function(...)
						func(...)

						if disconnector then
							disconnector:Disconnect()
						end
					end, category)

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
			elseif category == DataFlux.connectionStates.descendantAdded or category == DataFlux.connectionStates.descendantRemoved then
				function eventObj:Once(func: (descendant: DataEntry) -> RBXScriptConnection)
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

		if not referral then
			return nil
		end

		if entryLookup[index] and referral then
			if index == "Parent" then
				if not dataEntry.parentId or dataEntry.level == 1 then
					return DataFlux:GetPlayerFromUID(dataEntry.UID)
				else
					return GetProxy(userId, dataEntry.parentId)
				end
			elseif index == "Value" then
				return referral.AbsoluteValue
			else
				return referral[index]
			end
		end

		local secondReferral = GetRecord(userId, dataKey, dataEntry.level + 1, dataEntry.UID)
		return secondReferral and secondReferral.childrenData and secondReferral.childrenData[index]
	end,
	__newindex = function(dataEntry:DataEntry, index, value)
		local level, uid = dataEntry.level, dataEntry.UID
		local userId, dataKey = DataFlux:GetUserIdFromUID(uid), DataFlux:GetDataKeyFromUID(uid)
		local referral = GetRecord(userId, dataKey, level, uid)

		if not referral then
			if not playerData[userId] then return end
			error("Something went wrong with this dataEntry!")
			return
		end

		if index == "Parent" then
			error("You cannot change the parent of a dataEntry, Use 'AddChild' as an alternative instead.")
		elseif index == "Value" then
			local lastValue = referral.AbsoluteValue
			referral.AbsoluteValue = value

			if lastValue ~= value then
				DataFlux:FireConnections(DataFlux.connectionStates.changed, dataEntry)
				UpdateToClient(dataEntry, DataFlux.connectionStates.changed, value)
			end

			if referral.InstanceConnection and referral.InstanceConnection:IsA("ValueBase") then
				local s,w = pcall(function()
					referral.InstanceConnection.Value = dataEntry.AbsoluteValue
				end)
			end
		else
			rawset(referral, index, value)
		end
	end,
}

function CreateProxy(userId, uid, level, parentId, childrenData)
	local proxy = {
		UID = uid,
		level = level,
		parentId = parentId,
		childrenData = childrenData
	}

	if not proxyData[userId] then
		proxyData[userId] = {}
	end

	proxyData[userId][uid] = proxy

	setmetatable(proxy, dataEntryMetaTable)

	return proxy
end

local function IdentifyDefaults(class:Instance) --ValueBase -> Type
	if class:IsA("IntValue") or class:IsA("NumberValue") then
		return 0
	elseif class:IsA("StringValue") then
		return ""
	elseif class:IsA("BoolValue") then
		return false
	elseif class:IsA("CFrameValue") then
		return {
			["X Position"] = 0,
			["Y Position"] = 0,
			["Z Position"] = 0,
			["X Rotation"] = math.rad(0),
			["Y Rotation"] = math.rad(0),
			["Z Rotation"] = math.rad(0)
		}
	elseif class:IsA("Vector3Value") then
		return {
			["X Position"] = 0,
			["Y Position"] = 0,
			["Z Position"] = 0
		}
	elseif class:IsA("Color3Value") then
		return {
			R = 0,
			G = 0,
			B = 0
		}
	end

	return nil
end

local function GetDataFormat(dataStoreName, player) --Format current established data stores into arrays that will be saved/used for reference
	local reference = DataFlux.dataStores[dataStoreName].data
	local toReturn = {}

	for _, data in pairs(reference) do
		local name = data.Name
		local parent = data.Parent
		local class = data.Class
		local dataFunction = data.Function

		if parent == nil then
			local array = {
				--Name = name,
				Value = IdentifyDefaults(class),
				--AbsoluteValue = IdentifyDefaults(class),
				attributes = {

				},
				childrenData = {

				},
				ClassName = class and class.ClassName or "StringValue",
				UID = generateHyperUniqueID(player, dataStoreName)
			}

			toReturn[name] = array
		else
			if toReturn[parent] == nil then --always assume that the parent's parent is the player
				local array = {
					--Name = parent,
					Value = IdentifyDefaults(class),
					--AbsoluteValue = IdentifyDefaults(class),
					attributes = {

					},
					childrenData = {

					},
					ClassName = class and class.ClassName or "StringValue",
					UID = generateHyperUniqueID(player, dataStoreName),
				}

				toReturn[parent] = array
			end

			local array = {
				--Name = name,
				Value = IdentifyDefaults(class),
				--AbsoluteValue = IdentifyDefaults(class),
				attributes = {

				},
				childrenData = {

				},
				ClassName = class and class.ClassName or "StringValue",
				UID = generateHyperUniqueID(player, dataStoreName),
			}

			toReturn[parent].childrenData[name] = array
		end
	end

	return toReturn
end

local function TranslateAndSetValue(instance:Instance, dataValue) --Array -> ValueBase
	if instance:IsA("CFrameValue") then
		instance.Value = CFrame.new(
			dataValue["X Position"],
			dataValue["Y Position"],
			dataValue["Z Position"]
		) * CFrame.Angles(
			math.rad(dataValue["X Rotation"]),
			math.rad(dataValue["Y Rotation"]),
			math.rad(dataValue["Z Rotation"])
		)
	elseif instance:IsA("Vector3Value") then
		instance.Value = Vector3.new(
			dataValue["X Position"],
			dataValue["Y Position"],
			dataValue["Z Position"]
		)
	elseif instance:IsA("Color3Value") then
		instance.Value = Color3.fromRGB(
			dataValue.R,
			dataValue.G,
			dataValue.B
		)
	elseif instance:IsA("ValueBase") then  -- As long as it's a value-type instance
		instance.Value = dataValue  -- Directly save value.
	end
end

local function SetChildrenData(parent, childrenData) --Array -> Children/Descendants
	for i, subData in pairs(childrenData) do
		local name = i
		local class = subData.ClassName
		local childData = subData.Value
		local attributes = subData.attributes

		if name and class and childData then
			local subInstance = Instance.new(class)
			subInstance.Name = name
			subInstance.Parent = parent -- Set parent to target folder

			TranslateAndSetValue(subInstance, childData)

			if attributes then 
				for i, attributes in pairs(attributes) do 
					subInstance:SetAttribute(i, attributes) 
				end 
			end

			if #subData.childrenData > 0 then
				SetChildrenData(subInstance, subData.childrenData)
			end
		end 
	end 
end

local function ReturnAttributes(instance:Instance) --Attributes -> Array
	local attributes = {}
	for attName, attribute in pairs(instance:GetAttributes()) do
		attributes[attName] = attribute
	end

	return attributes
end

local function GetChildrenData(instance:Instance) --Children/Descendants -> Array
	local childrenData = {}
	for i, subInstance in ipairs(instance:GetChildren()) do
		childrenData[subInstance.Name] = {
			className = subInstance.ClassName,
			Name = subInstance.Name,
			Value = TranslateValue(subInstance),
			attributes = ReturnAttributes(subInstance),
			childrenData = #instance:GetChildren() > 0 and GetChildrenData(subInstance) or {},
		}
	end

	return childrenData
end

local function TranslateInstanceToArray(dataInstance) --Combination of all previous functions, conversion to array
	return {
		attributes = ReturnAttributes(dataInstance),
		childrenData = GetChildrenData(dataInstance),
		Value = TranslateValue(dataInstance),
		className = dataInstance.ClassName or "StringValue",
	}
end


local instanceConnections = {}

local dataListeners = {
	changed = {},
	destroying = {},
	childAdded = {},
	childRemoved = {},
	attributeChanged = {}
}

local onSaveFunctions = {}
local onSave = {}

local function Save(player: Player, dataStoreName:string, endSession:boolean, translateOnly:boolean) --self explanatory
	if not player or not DataFlux:HasLoaded(player) then return end --do NOT save when the player hasn't loaded yet!

	local lastSaving
	local function ExecuteOnKey(dataKey)
		for saveUid, saveFunction in pairs(onSaveFunctions) do
			local ok, err = pcall(saveFunction, player, dataKey, endSession, translateOnly)
			if not ok then
				warn("DataFlux: OnSave callback failed for", player.Name, "-", err)
			end
		end

		-- Iterate through each entry defined in the DataTable.
		local profile = profileCatalyst[dataKey] and profileCatalyst[dataKey][player]
		local store = playerData[player.UserId] and playerData[player.UserId][dataKey]

		if not profile or not store then
			if game.Players:FindFirstChild(player.Name) and DataFlux.DEBUG_PRINT_SAVE_DATA then
				warn("Profile not loaded for", player.Name, "in data store:", dataKey)
			end
		else
			local ok, err = pcall(function()
				profile.Data = SerializeData(store)

				if not translateOnly then
					if player and dataKey and profileCatalyst and DataFlux.DEBUG_PRINT_SAVE_DATA then
						warn(profile)
					end

					lastSaving = dataKey
					profileCatalyst:Save(player, dataKey)
				end
			end)

			if not ok then
				warn("DataFlux: failed to save", dataKey, "for", player.Name, "-", err)
			end
		end
	end

	if dataStoreName then
		ExecuteOnKey(dataStoreName)
		return
	end

	for dataKey, dataStoreInfo in pairs(DataFlux.dataStores) do
		if not dataStoreName or dataStoreName == dataKey then
			ExecuteOnKey(dataKey)
		end
	end

	if lastSaving and endSession then
		local ok, err = pcall(function()
			profileCatalyst:Save(player, lastSaving, true)
		end)

		if not ok then
			warn("DataFlux: failed to end session for", player.Name, "-", err)
		end
	end
end

function DataFlux:SavePlayer(player, dataStoreName:string, endSession:boolean, translateOnly:boolean)
	if not player then  -- If no specific player is provided...
		for _, plr in ipairs(game.Players:GetPlayers()) do  -- Iterate through all players...
			if not plr:FindFirstChild("FailedLoad") then  -- Check that they haven't failed loading previously...
				Save(plr, dataStoreName, endSession, translateOnly)  -- Save their data.
			end  
		end  
	else  -- If a specific player is provided...
		if player:FindFirstChild("FailedLoad") then return end  -- Skip saving if they failed loading previously.
		Save(player, dataStoreName, endSession, translateOnly)  -- Save their individual data.
	end  
end

function onSave:Connect(func:(player:Player, dataStoreName:string, endSession:boolean, translateOnly:boolean)->())
	local saveUID = NextListenerKey()
	local disconnector = {Connected = true}
	function disconnector:Disconnect()
		disconnector.Connected = false
		onSaveFunctions[saveUID] = nil
	end

	onSaveFunctions[saveUID] = func

	return disconnector
end

DataFlux.OnSave = onSave

function DataFlux:EstablishDataGroup(dataName, data:{{}}):ReturnThis
	local functionTable = {}

	if DataFlux.dataStores[dataName] ~= nil then --If there is also a data group for it
		for i, datum in ipairs(data) do
			local newDatum = { --only keeps relevant keys
				Name = datum.Name,
				Parent = datum.Parent,
				Class = datum.Class,
				Function = datum.Function
			}

			table.insert(DataFlux.dataStores[dataName]["data"], newDatum)
		end
	else
		DataFlux.dataStores[dataName] = {} -- Add new data group configuration to the list.
		DataFlux.dataStores[dataName]["data"] = data -- Add new data group configuration to the list.
	end

	function functionTable:Abstractify()
		DataFlux.dataStores[dataName]["abstracted"] = true
	end

	DataFlux.dataStores[dataName]["autosave"] = true
	function functionTable:DisableAutoSave()
		DataFlux.dataStores[dataName]["autosave"] = false
	end

	function functionTable:Silent()
		DataFlux.dataStores[dataName]["silent"] = true
	end

	return functionTable
end

export type ReturnThis = {
	Abstractify: (self: ReturnThis) -> (),
	DisableAutoSave: (self: ReturnThis) -> ()
}

export type OnInitialize = {
	Connect: (self: OnInitialize, func: (Player:Player, DataEntry:DataEntry) -> ()) -> Config,
}

export type ToReturn = {
	Name: string,
	Parent: Instance,
	Class: string,
	Function: () -> (),
	OnInitialize: OnInitialize,
	EstablishDataGroup: (self: ToReturn, dataName: string) -> ReturnThis
}

export type Config = {
	Name: string,
	Parent: string | nil,
	Class: Instance | (string) -> Instance,
	Function: ((Player: Player, DataEntry: DataEntry) -> ()) | nil,
	EstablishDataGroup: (self: Config, DataName: string) -> ReturnThis
}

function DataFlux.new(dataName:string, parentName:string, instanceClass:Instance) : ToReturn
	local config: Config = {
		Name = dataName, --Name of the instance
		Parent = parentName or nil, --The name of the parent of this instance, if it doesn't exist, the script will make a new folder inside the player named this string
		Class = instanceClass or Instance.new("Folder"), --Example: Instance.new("IntValue"), This will be the class of the instance
		Function = nil, --Callback function, The script will fire this function after the instance is properly Created
	}

	type dataConfig = {
		EstablishDataGroup: (self: dataConfig, (DataName:string) -> ()) -> nil
	}

	type dataConnector = {
		Connect: (self: dataConnector, func: (Player:Player, DataEntry:DataEntry) -> ()) -> dataConfig,
	}

	local dataConnector:dataConnector = {}

	function dataConnector:Connect(callback) : Config
		if callback and typeof(callback) == "function" then
			config.Function = callback
		end

		return config
	end

	local function Finalize()
		return config
	end

	function config:EstablishDataGroup(dataName:(string)->{})  :ReturnThis
		assert(typeof(dataName) == "string", "expected DataName to be string!")

		local returnThis: ReturnThis = DataFlux:EstablishDataGroup(dataName, {config})

		return returnThis
	end

	local toReturn:ToReturn = {
		Name = config.Name,
		Parent = config.Parent,
		Class = config.Class,
		Function = config.Function, 
		OnInitialize = dataConnector
	}

	function toReturn:EstablishDataGroup(dataName:(string)->{}) :ReturnThis
		assert(typeof(dataName) == "string", "expected DataName to be string!")

		local returnThis: ReturnThis = DataFlux:EstablishDataGroup(dataName, {config})

		return returnThis
	end

	return toReturn
end

local playerCoroutines = {}
export type ReturnAncestor = {
	WithAncestor: (self: ReturnAncestor, ancestorName: string) -> DataEntry,
}
function DataFlux:GetStore(storeName:string)
	local returnPlayer = {storeName = storeName}
	function returnPlayer:OfPlayer(player:Player|number|string) : ReturnAncestor
		local returnAncestor = {}
		local id = player
		if typeof(player) == "Instance" then
			id = player.UserId
		elseif typeof(player) == "string" then
			id = game.Players:FindFirstChild(player) and game.Players:FindFirstChild(player).UserId
		end

		if not id then warn("Invalid Player!") return end

		if not playerData[id] then warn("Player left!") return end

		local data = playerData[id][returnPlayer.storeName]

		function returnAncestor:WithAncestor(ancestorName:string) : DataEntry
			local returnChild = {}
			local level = data and data[1] 
			local ancestor 

			if not level then return end

			for id, item in pairs(level) do
				if item.Name == ancestorName then
					ancestor = item
					break
				end
			end

			local proxy = ancestor and proxyData[id] and proxyData[id][ancestor.UID]

			if not proxy and ancestor then
				proxy = CreateProxy(id, ancestor.UID, 1, nil, ancestor.childrenData)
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

		if not id then warn("Invalid Player!") return end

		local storeName = returnPlayer.storeName

		local function Ready()
			local userStore = playerData[id]
			return userStore and userStore[storeName] and userStore[storeName][1]
		end

		if not Ready() then
			repeat
				task.wait(0.02)
			until Ready() or not game.Players:GetPlayerByUserId(id)
		end

		return returnPlayer:OfPlayer(player)
	end

	return returnPlayer
end

function ApplyDataEntryProperties(dataEntry:DataEntry)
	if dataEntry.InstanceConnection then
		local instance = dataEntry.InstanceConnection

		local connection = instance.Changed:Connect(function()
			if dataEntry.InstanceConnection and dataEntry.InstanceConnection:IsA("ValueBase") then
				dataEntry.Value = dataEntry.InstanceConnection.Value
			end
		end)

		local attributeConnection = instance.AttributeChanged:Connect(function(attributeName)
			local newValue = instance:GetAttribute(attributeName)
			if dataEntry.attributes[attributeName] ~= newValue then
				DataEntryFunctions.SetAttribute(dataEntry, attributeName, newValue)
			end
		end)

		instance.Destroying:Once(function()
			if connection then
				connection:Disconnect()
			end
			if attributeConnection then
				attributeConnection:Disconnect()
			end
		end)
	end

	return dataEntry
end

local function InitialEntrySetups(player, dataKey, dataEntry:DataEntry, level:number, data:{any}) : DataEntry
	dataEntry.Name = data.Name
	dataEntry.ClassName = data.Class.ClassName
	dataEntry.InstanceConnection = data.Class
	dataEntry.UID = generateHyperUniqueID(player, dataKey)
	dataEntry.level = level
	dataEntry.AbsoluteValue = TranslateValue(data.Class)
	dataEntry.attributes = {}
	dataEntry.childrenData = {}
	dataEntry.functionConnections = {
		[DataFlux.connectionStates.changed] = {},
		[DataFlux.connectionStates.childAdded] = {},
		[DataFlux.connectionStates.childRemoved] = {},
		[DataFlux.connectionStates.descendantAdded] = {},
		[DataFlux.connectionStates.descendantRemoved] = {},
		[DataFlux.connectionStates.destroying] = {},
		[DataFlux.connectionStates.attributeChanged] = {},
	}

	dataEntry.AssignedStore = dataKey
	dataEntry = ApplyDataEntryProperties(dataEntry)

	playerData[player.UserId][dataKey][1][dataEntry.UID] = dataEntry

	return CreateProxy(player.UserId, dataEntry.UID, 1, nil, dataEntry.childrenData)
end

local function RecursiveSync(dataEntry: DataEntry, savedData: {any})
	if savedData.Value ~= nil then
		dataEntry.AbsoluteValue = savedData.Value
	end

	local attributes = savedData.attributes or {}
	for attrName, attrValue in pairs(attributes) do
		if type(attrName) == "string" and attrValue ~= nil then
			dataEntry:SetAttribute(attrName, attrValue)
		end
	end

	local savedChildren = savedData.childrenData or {}
	local currentChildren = {}
	for childName, childData in pairs(savedChildren) do
		if (type(childName) == "string" or type(childName) == "number") and type(childData) == "table" then
			local existingChild = dataEntry:FindFirstChild(childName)

			if existingChild then
				RecursiveSync(existingChild, childData)
			elseif childData.ClassName then
				local newChild = dataEntry:AddChild(
					childName,
					childData.Value or childData.AbsoluteValue,
					childData.ClassName
				)

				if newChild then
					RecursiveSync(newChild, childData)
				end
			end
			currentChildren[childName] = true
		end
	end

	local pid, dkey = DataFlux:GetUserIdFromUID(dataEntry.UID), DataFlux:GetDataKeyFromUID(dataEntry.UID)
	for _, child in pairs(dataEntry:GetChildren()) do
		if not currentChildren[child.Name] then
			child:Destroy()
		end
	end

	return dataEntry
end

local function EntrySyncData(dataEntry:DataEntry, savedData)
	return RecursiveSync(dataEntry, savedData)
end

function DataFlux:LoadPlayer(player: Player, dataStoreName: string)
	local playerTable = {}

	if not player or player.Parent == nil then return end

	if not playerData[player.UserId] then
		playerData[player.UserId] = {}
	end

	if not proxyData[player.UserId] then
		proxyData[player.UserId] = {}
	end

	local toLoad = {}
	local dataKeys = 0
	for dataKey, dataStoreInfo in pairs(DataFlux.dataStores) do
		if dataStoreName and dataKey ~= dataStoreName then
			continue
		end

		toLoad[dataKey] = dataStoreInfo
		dataKeys += 1
	end

	local loadedKeys = 0
	local failedLoad = false

	for dataKey, dataStoreInfo in pairs(toLoad) do
		if dataStoreName and dataKey ~= dataStoreName then
			continue
		end

		task.spawn(function()
			local ok, err = pcall(function()
				local coroutineTable = {}

				profileCatalyst:Load(player, dataKey, GetDataFormat(dataKey, player))
				if HasLeft(player) then return end

				local savedData = profileCatalyst[dataKey] and profileCatalyst[dataKey][player]
				local newStoreTable = playerData[player.UserId] and playerData[player.UserId][dataKey]

				if not playerData[player.UserId][dataKey] then
					playerData[player.UserId][dataKey] = {[1] = {}}
				end

				if not newStoreTable then
					newStoreTable = playerData[player.UserId][dataKey]
				end

				for _, data in pairs(dataStoreInfo.data) do
					if HasLeft(player) then break end

					local entryOk, entryErr = pcall(function()
						local name = data.Name
						local parentName = data.Parent
						local class = data.Class and data.Class:Clone()
						local dataFunction = data.Function

						if class then
							class.Name = name
						end

						-- Handle parent resolution
						local parentInstance, parentEntry = nil, {}
						local parent = 0 --different modes that executes the same function
						if not parentName then
							-- Root-level entry
							parent = 1
							parentInstance = player
						else
							parent = 2
							-- Child entry - find or create parent
							parentInstance = player:FindFirstChild(parentName)
							if not parentInstance then
								parentInstance = Instance.new("Folder")
								parentInstance.Name = parentName
								parentInstance.Parent = player
							end

							-- Get or create parent entry
							if newStoreTable[1] then
								for uid, entry in pairs(newStoreTable[1]) do
									if entry.Name == parentName then
										parentEntry = proxyData[player.UserId][uid] or CreateProxy(player.UserId, uid, 1, nil, entry.childrenData)
										parent = 0
										break
									end
								end
							end
						end

						local function CreateParent()
							parentEntry = InitialEntrySetups(player, dataKey, parentEntry, 1, {
								Name = parent == 1 and name or parentName,
								Class = parent == 1 and class or parentInstance
							})

							parentEntry = CreateProxy(player.UserId, parentEntry.UID, 1, nil, {})
						end

						if parent > 0 then
							CreateParent()
						end

						-- Create the new entry
						local newEntry
						if parentName then
							-- Child entry
							local default = IdentifyDefaults(class)
							local className = class.ClassName
							class:Destroy()

							if not parentEntry or not next(parentEntry) then
								--warn(parentEntry, "parent: ", parentName, "not found")
								--CreateParent()
							end

							newEntry = parentEntry:AddChild(name, default, className)

							class = newEntry.InstanceConnection
						else
							-- Root entry
							newEntry = CreateProxy(player.UserId, parentEntry.UID, 1, nil, parentEntry.childrenData)
						end

						-- Handle abstraction
						if dataStoreInfo.abstracted then
							if class then class:Destroy() end
							newEntry.InstanceConnection = nil
							if parentInstance ~= player then
								parentInstance:Destroy()
								if parentEntry then
									parentEntry.InstanceConnection = nil
								end
							end
						elseif class and not parentName then
							class.Parent = parentInstance
							newEntry.InstanceConnection = class
						end

						-- Load saved data if available
						if savedData and savedData.Data then
							local parentData = parentName and savedData.Data[parentName]
							local dataToLoad = parentData and parentData.childrenData[name] or savedData.Data[name]
							if dataToLoad then
								RecursiveSync(newEntry, dataToLoad)
								if newEntry.InstanceConnection then
									TranslateAndSetValue(newEntry.InstanceConnection, dataToLoad.Value)
									for attrName, attrValue in pairs(dataToLoad.attributes or {}) do
										newEntry.InstanceConnection:SetAttribute(attrName, attrValue)
									end
								end
							end
						end

						-- Execute data function if provided
						if dataFunction then
							local entryToPass: DataEntry
							if parentName then
								entryToPass = proxyData[player.UserId][newEntry.UID] or CreateProxy(player.UserId, newEntry.UID, newEntry.level, newEntry.parentId, {})
							else
								entryToPass = proxyData[player.UserId][parentEntry.UID] or CreateProxy(player.UserId, parentEntry.UID, newEntry.level, nil, {})
							end

							table.insert(coroutineTable, task.spawn(dataFunction, player, entryToPass))
						end

						if not proxyData[player.UserId] then
							proxyData[player.UserId] = {}
						end
					end)

					if not entryOk and not HasLeft(player) then
						warn(("DataFlux: failed to load entry '%s' (store '%s') for %s: %s"):format(
							tostring(data.Name), tostring(dataKey), player.Name, tostring(entryErr)
							))
					end
				end

				playerCoroutines[player.UserId] = coroutineTable
			end)

			if not ok then
				failedLoad = true
				warn(("DataFlux: failed to load store '%s' for %s: %s"):format(
					tostring(dataKey), player.Name, tostring(err)
					))
			end

			loadedKeys += 1
		end)
	end

	repeat
		task.wait()
	until loadedKeys >= dataKeys or HasLeft(player)

	if HasLeft(player) or failedLoad then return end

	succesfulLoad[player.UserId] = true
end

function DataFlux:WaitForLoad(player:Player)
	repeat task.wait() until succesfulLoad[player.UserId] or player.Parent == nil

	return succesfulLoad[player.UserId] == true
end

function DataFlux:HasLoaded(player:Player)
	return succesfulLoad[player.UserId]
end

function DataFlux:HasConcluded(player:Player)
	return not playerData[player.UserId]
end

function DataFlux:WaitForConclusion(player:Player)
	local userId = player.UserId
	local stillLoaded = playerData[userId]
	repeat
		stillLoaded = playerData[userId]
		task.wait()
	until not stillLoaded
end

function DataFlux.Init(beforeLoadFunction:(Player:Player)->()?) --Handles load, and session ends
	local function SafeLoad(player)
		local ok, err = pcall(function()
			DataFlux:LoadPlayer(player)
		end)

		if not ok then
			warn("DataFlux: LoadPlayer failed for", player.Name, "-", err)
		end
	end

	for _, player in ipairs(game.Players:GetPlayers()) do
		SafeLoad(player)
	end

	game.Players.PlayerAdded:Connect(function(player)
		if beforeLoadFunction and typeof(beforeLoadFunction) == "function" then
			local ok, err = pcall(beforeLoadFunction, player)
			if not ok then
				warn("DataFlux: beforeLoadFunction failed for", player.Name, "-", err)
			end
		end

		SafeLoad(player)
	end)

	local clonedTable = DataFlux.dataStores

	local function PlayerRemoving(player)
		local userId = player.UserId
		local coroutineTable = playerCoroutines[userId]

		for dataStoreName, dataStoreInfo in pairs(clonedTable) do
			if dataStoreInfo.autosave then
				local ok, err = pcall(function()
					DataFlux:SavePlayer(player, dataStoreName, true)
				end)

				if not ok then
					warn("DataFlux: failed to save", dataStoreName, "for", player.Name, "-", err)
				end
			end
		end

		if coroutineTable then
			for i,coroutineLoop in ipairs(coroutineTable) do
				pcall(coroutine.close, coroutineLoop)
			end

			table.clear(coroutineTable)
		end

		succesfulLoad[userId] = nil
		playerCoroutines[userId] = nil
		playerData[userId] = nil
		proxyData[userId] = nil
		eventFunctionData[userId] = nil
		cachedClients[userId] = nil
		clientLoadedStores[userId] = nil
	end

	game.Players.PlayerRemoving:Connect(function(player)
		PlayerRemoving(player)
	end)

	game:BindToClose(function()
		for i,player in pairs(game.Players:GetPlayers()) do
			PlayerRemoving(player)
		end
	end)

	task.spawn(function()
		while task.wait(30) do
			local ok, err = pcall(function()
				for playerId, dataStoreInfo in pairs(playerData) do
					local player = game.Players:GetPlayerByUserId(playerId)
					player = player and game.Players:FindFirstChild(player.Name)

					if not player then
						playerData[playerId] = nil
						proxyData[playerId] = nil
						eventFunctionData[playerId] = nil
					end
				end
			end)

			if not ok then
				warn("DataFlux: cleanup pass failed -", err)
			end
		end
	end)

	task.spawn(function()
		if true then return end --disabled temporarily

		while task.wait(DataFlux.TRANSLATION_RATE) do
			for i,player in ipairs(game.Players:GetPlayers()) do
				task.spawn(function()
					if playerData[player.UserId] then
						for dataKey, stores in pairs(playerData[player.UserId]) do
							local onDataFlux = DataFlux.dataStores[dataKey]

							if onDataFlux and onDataFlux.autosave then
								DataFlux:SavePlayer(player, nil, nil, true)
							end
						end
					end
				end)

				task.wait(.1)
			end
		end
	end)

	if FluxClient.RemoteLoad then
		FluxClient.RemoteLoad.OnServerEvent:Connect(function(player, targetPlayer, targetDataStore, retrievalType, retrievalEvents, attributes, unload)
			local userId
			if typeof(targetPlayer) == "Instance" then
				userId = targetPlayer.UserId
			else
				userId = targetPlayer
			end

			local function LoadStore()
				local store = playerData[userId] and playerData[userId][targetDataStore]

				if unload and store then
					local targetCache = cachedClients[userId]

					if targetCache then
						if targetCache[targetDataStore] then
							targetCache[targetDataStore][player.UserId] = nil
						end

						if not next(targetCache) then
							clientLoadedStores[userId] = nil
						elseif targetCache[targetDataStore] and not next(targetCache[targetDataStore]) and clientLoadedStores[userId] then
							clientLoadedStores[userId][targetDataStore] = nil
						end
					end

					return
				end

				if DataFlux.unloadable[userId] and DataFlux.unloadable[userId][targetDataStore] then warn("Failed to load datastore:", targetDataStore," for: ", player, "loading is prohibited for this class!") return end

				--let the player know it been removed
				if not store then
					SafeFireClient(FluxClient.RemoteLoad, player, nil, targetPlayer, targetDataStore, true)
					return
				end

				if store then
					if not clientLoadedStores[userId] then
						clientLoadedStores[userId] = {}
					end

					clientLoadedStores[userId][targetDataStore] = true

					if not cachedClients[userId] then
						cachedClients[userId] = {}
					end

					if not cachedClients[userId][targetDataStore] then
						cachedClients[userId][targetDataStore] = {}
					end

					local newEvents, newAttr = {}, {}
					if retrievalEvents then
						for key,value in pairs(retrievalEvents) do
							newEvents[value] = true
						end
					end

					if attributes then
						for key,value in pairs(attributes) do
							newAttr[value] = true
						end
					end

					cachedClients[userId][targetDataStore][player.UserId] = {
						retrievalType = retrievalType,
						retrievalEvents = newEvents,
						attributes = newAttr,
					}

					SafeFireClient(FluxClient.RemoteLoad, player, store, userId, targetDataStore)
				end
			end

			if not succesfulLoad[userId] then
				repeat
					task.wait(.02)
				until succesfulLoad[userId] or player.Parent == nil or not game.Players:GetPlayerByUserId(userId)
			end

			if player.Parent == nil then return end

			if not succesfulLoad[userId] then
				SafeFireClient(FluxClient.RemoteLoad, player, nil, targetPlayer, targetDataStore, true)
				return
			end

			if not targetDataStore then
				local stores = playerData[userId]

				if stores then
					for storeName, _ in pairs(stores) do
						targetDataStore = storeName
						LoadStore()
					end
				end
			else
				LoadStore()
			end
		end)

		task.spawn(function()
			while true do
				local delta = task.wait(31) --intervals of six

				local ok, err = pcall(function()
					for targetId, stores in pairs(cachedClients) do
						if not next(stores) then
							cachedClients[targetId] = nil
							continue
						end

						local toRemove = {}
						for storeName, clients in pairs(stores) do
							if not next(clients) then
								toRemove[storeName] = true
							else
								for userId, info in pairs(clients) do
									local clientPlayer = game.Players:GetPlayerByUserId(userId)
									if not clientPlayer then cachedClients[targetId][storeName][userId] = nil continue end
									if not playerData[targetId] or not playerData[targetId][storeName] then cachedClients[targetId][storeName][userId] = nil continue end 

									SafeFireClient(FluxClient.RemoteLoad, clientPlayer, playerData[targetId][storeName], targetId, storeName)
								end
							end
						end

						if next(toRemove) then
							for storeName, _ in pairs(toRemove) do
								cachedClients[targetId][storeName] = nil
							end
						end
					end
				end)

				if not ok then
					warn("DataFlux: client refresh pass failed -", err)
				end
			end
		end)
	end
end

return DataFlux