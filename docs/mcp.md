# 控制面 / CLI / MCP

Debug 构建会在 App 内启动控制面，监听 `127.0.0.1:8787`（release 包不开放）。

```bash
adb forward tcp:8787 tcp:8787
curl -s http://127.0.0.1:8787/status
```

HTTP 接口：`/health` `/status` `/presets` `/ladder` `/stats` `/apps`（GET）与
`/start` `/stop` `/pause` `/ladder/next` `/ladder/select` `/model` `/apps`（POST）。

命令行工具：

```bash
fvm dart run tools/weaknet/bin/weaknet.dart doctor    # 环境自检
fvm dart run tools/weaknet/bin/weaknet.dart status
fvm dart run tools/weaknet/bin/weaknet.dart presets
fvm dart run tools/weaknet/bin/weaknet.dart start --code A3
fvm dart run tools/weaknet/bin/weaknet.dart next      # 下一档
fvm dart run tools/weaknet/bin/weaknet.dart sweep --axis B --dwell 3
```

子命令：`doctor` `status` `presets` `ladder` `start` `stop` `pause` `next`
`goto` `model` `apps` `apps-set` `stats` `sweep`。
全局参数：`-d/--device`、`--host`、`-p/--port`、`--json`。

MCP 服务（供 AI 客户端调用）：

```bash
fvm dart run tools/weaknet/bin/weaknet_mcp.dart
```

提供 13 个工具：`weaknet_status` `weaknet_list_presets` `weaknet_ladder_info`
`weaknet_start` `weaknet_stop` `weaknet_pause` `weaknet_ladder_next`
`weaknet_ladder_select` `weaknet_set_model` `weaknet_list_apps`
`weaknet_set_app_filter` `weaknet_sample_stats` `weaknet_ladder_sweep`。
