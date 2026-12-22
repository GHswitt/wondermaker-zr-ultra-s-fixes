#!/usr/bin/env python3
"""Translate the vendor's Chinese Klipper messages to English (ZR Ultra-S, System 1.1.13).

Usage: translate-messages.py [--undo] KLIPPY_DIR CONFIG_DIR
  e.g. python3 translate-messages.py ~/klipper/klippy ~/printer_data/config

Only texts shown in the console, as an error or as a macro/command description. Comments and
texts that only go to klippy.log stay Chinese. Can be run again (after a vendor update): text
already translated is skipped, text not found is reported. Writes a file only if it changed.
--undo puts the vendor's Chinese texts back.
Code changes need `sudo systemctl restart klipper`, config changes a RESTART.
"""
import os, re, sys

KLIPPY = {
 'extras/collision_detect.py': [
  ('[collision_detect] 未能定位到传感器: ', '[collision_detect] Sensor not found: '),
  ('[collision_detect] 传感器未找到 batch_bulk 控制器', '[collision_detect] The sensor has no batch_bulk controller'),
  ('检测到异常碰撞/堵转冲击: {peak', 'Collision or stall detected, impact: {peak'),
  (' G), 设定阈值: ', ' G), threshold: '),
  ('!! 碰撞拦截: {msg}，暂停打印...', '!! Collision: {msg}, pausing the print...'),
  ('!! [碰撞急停已触发] !!', '!! [Emergency stop: collision] !!'),
  ('已中断动作并保护机械结构！', 'The move was stopped to protect the mechanics!'),
  ('碰撞检测已启用 (阈值: ', 'Collision detection on (threshold: '),
  ('碰撞检测已禁用', 'Collision detection off'),
  ('碰撞阈值已设为: ', 'Collision threshold set to: '),
  ('连续触发窗口已设为: ', 'Consecutive hits needed set to: '),
  ('触发动作已设为: ', 'Action on collision set to: '),
  ('>>> [高频标定开启] 持续 {seconds:.1f} 秒！请在此期间【持续晃动或敲击工具头】...',
   '>>> [Calibration started] for {seconds:.1f} seconds! Keep shaking or tapping the tool head during this time...'),
  ('>>> 开始高频数据捕获...', '>>> Recording sensor data...'),
  ('未处于标定模式', 'Calibration is not running'),
  ('[LIS2DW 标定报告] (单位: m/s²)', '[LIS2DW calibration report] (unit: m/s²)'),
  # The vendor writes "in 5 seconds", but SECONDS can be set
  ('• 5秒捕获高频点数: {count} 点', '• Samples recorded: {count}'),
  ('• 捕获最大冲击 (Peak): ', '• Largest impact (peak): '),
  ('• ★ 推荐安全碰撞阈值: ', '• ★ Recommended safe threshold: '),
  ('(建议在 printer.cfg 设置 threshold: ', '(suggested for printer.cfg, threshold: '),
  ('===== 最大冲击点 Top 10 =====', '===== Top 10 impacts ====='),
  ('| 模长:{mag', '| magnitude:{mag'),
  ('-> 冲击:{imp', '-> impact:{imp'),
 ],
 'extras/tools_calibrate_core.py': [
  ('[ToolsCalibrate] 异常兜底：已自动禁用碰撞检测。',
   '[ToolsCalibrate] Stopped by an error: collision detection was switched off.'),
  ('[ToolsCalibrate] 自动禁用碰撞检测失败: ',
   '[ToolsCalibrate] Could not switch off collision detection: '),
 ],
 'extras/error_mcu.py': [
  ('CS传感器有问题，请检查一下接线！', 'Problem with the CS sensor (load cell), please check its wiring!'),
 ],
 'configfile.py': [
  ('desc="保存数据但不重启"', 'desc="Save the config data without a restart"'),
 ],
}
CONFIG = {
 'change_macros.cfg': [
  ('M118 重试判断', 'M118 Tool change: checking whether a retry is needed'),
  ('"修改当前值为%d"', '"Mounted tool corrected to T%d"'),
 ],
 'macros.cfg': [
  ('description: Z偏移校准，请先开启热床预热', 'description: Z offset calibration, preheat the bed first'),
  ('description: 恢复设置挤出机流量百分比', 'description: Reset the flow of all extruders to 100 %'),
 ],
 'offset_calibrate.cfg': [
  ('M118 预热下一个工具头 T{next_T}', 'M118 Preheating the next tool T{next_T}'),
 ],
 'test_macro.cfg': [
  ('description: 最大功率测试', 'description: Test: maximum power'),
  ('description: XY轴移动测试', 'description: Test: X/Y movement'),
  ('description: 换头擦嘴测试', 'description: Test: tool change with nozzle wipe'),
  ('description: 喷头升降温度测试', 'description: Test: heat and cool the nozzles'),
  ('description: 热床升降温度测试', 'description: Test: heat and cool the bed'),
  ('description: 平台升降测试', 'description: Test: bed up and down'),
  ('description: 换头测试', 'description: Test: tool change'),
  ('description: 探针触发测试', 'description: Test: probe trigger'),
 ],
}

def run(base, table, undo=False):
    missing = 0
    for name, pairs in table.items():
        path = os.path.join(base, name)
        with open(path, encoding='utf-8', newline='') as f:
            old = new = f.read()
        done = skipped = 0
        for zh, en in pairs:
            src, dst = (en, zh) if undo else (zh, en)
            # whole text only: "换头测试" must not match inside a longer description
            pat = re.escape(src) + (r'(?=\s*$)' if src.startswith('description') else '')
            new, n = re.subn(pat, lambda m: dst, new, flags=re.M)
            if n:
                done += n
            elif dst in new:
                skipped += 1
            else:
                missing += 1
                print('NOT FOUND in %s: %s (%s)' % (name, src, dst))
        if new != old:
            tmp = path + '.tmp'
            with open(tmp, 'w', encoding='utf-8', newline='') as f:
                f.write(new)
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
            os.replace(tmp, path)
        print('%s: %d %s, %d already done' % (name, done, 'restored' if undo else 'translated',
                                              skipped))
    return missing

if __name__ == '__main__':
    args = sys.argv[1:]
    undo = '--undo' in args
    args = [a for a in args if a != '--undo']
    if len(args) != 2:
        sys.exit(__doc__)
    sys.exit(1 if run(args[0], KLIPPY, undo) + run(args[1], CONFIG, undo) else 0)
