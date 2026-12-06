-- bedstatus.lua — 床位粒度保洁状态（beds JSON 条目增加 status 字段：'dirty'=待保洁，缺省=干净）
--
-- 口径：
--   床位订单退房   → 仅该床位 status='dirty'（房间 base_status 不动）
--   整房订单退房   → 房间 base_status='dirty'（房间级逻辑不变）
--   完成保洁（床位）→ 清除该床位 status 字段
--   展示层兼容     → 床位房 base_status='dirty' 且无床位标记（历史数据）视为全部床位待保洁
--
-- 实现约束：lib 模块拿不到注入的 json 全局，与 mtassign 相同由调用方传入 json 模块。
-- 写回时 beds 传 Lua table（ORM 自动序列化为 JSON），读回是 JSON 字符串需自行 decode。

local M = {}

local state = require("state")

-- 解析 beds 字段：已解析数组原样返回，JSON 字符串 decode；无床位返回 nil
function M.parseBeds(bedsField, json)
    if bedsField == nil or bedsField == "" then return nil end
    if type(bedsField) == "table" then return bedsField end
    local ok, arr = pcall(json.decode, bedsField)
    if ok and type(arr) == "table" then return arr end
    return nil
end

-- 生成「标记床位脏/干净」的 ORM 更新步骤（.data，供 transaction 组装）
--   dirty=true  → 该床位 status='dirty'（完成保洁传 false 清除标记）
--   房间无床位 / 床位名不存在时返回 nil（调用方回退房间级逻辑）
function M.bedStep(sid, roomId, bedName, dirty, now, json)
    local res = state.orm().table({"rooms"}).where({store_id = sid, id = roomId}).find({}).exec("base")
    if res.err ~= nil or type(res.res) ~= "table" or res.res[1] == nil then return nil end
    local room = res.res[1]
    local beds = M.parseBeds(room.beds, json)
    if beds == nil or next(beds) == nil then return nil end

    local hit = false
    local norm = {}
    for _, b in ipairs(beds) do
        local nb = { name = tostring(b and b.name or ""), price = tonumber(b and b.price or 0) or 0 }
        local st = tostring(b and b.status or "")
        if st ~= "" then nb.status = st end
        if nb.name ~= "" and nb.name == tostring(bedName) then
            hit = true
            if dirty then
                nb.status = "dirty"
            else
                nb.status = nil
            end
        end
        norm[#norm + 1] = nb
    end
    if not hit then return nil end

    return state.orm().table({"rooms"}).where({store_id = sid, id = roomId})
        .update({{beds = norm, updated_at = now}}).data
end

return M
