# 桌面面板与开机视觉回归检查

这份文档固定 Ezhou Linux 的两个易回归区域：

1. XFCE 底部面板与 Whisker 开始菜单；
2. BIOS（isolinux/VESA）与 GRUB 启动菜单背景。

修改相关文件后，必须运行本文末尾的测试。只确认“文件存在”或搜索
某个字符串不算通过；要用配置消费者能够识别的方式验证。

## 一、XFCE 面板配置

权威文件：

```text
overlay/includes.chroot/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml
```

构建时，`0065-ezhou-xfce-defaults.hook.chroot` 会把它同时复制到
`/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/`。

### 必须保持的路径层级

XFCE 从 `/panels/panel-N` 读取面板几何和插件列表，从 `/plugins/plugin-N`
读取插件定义。正确的结构是：

```xml
<property name="panels" type="array">
  <value type="int" value="1"/>
  <property name="panel-1" type="empty">
    <property name="plugin-ids" type="array">
      <value type="int" value="1"/>
    </property>
  </property>
</property>
<property name="plugins" type="empty">
  <property name="plugin-1" type="string" value="whiskermenu"/>
</property>
```

以下写法是错误的：

```xml
<property name="panels" type="array">
  <value type="int" value="1"/>
</property>
<property name="panel-1" type="empty">
  ...
</property>
```

后者会把配置暴露成 `/panel-1`，而 XFCE 读取的是 `/panels/panel-1`。
桌面壁纸和图标可以正常显示，但底部面板、任务栏和开始菜单不会出现。

### 面板参数约束

- `position` 必须是字符串 `p=12;x=0;y=0`，表示屏幕底部。
- `length` 必须是 `double`，值 `100.000000` 表示横跨整个屏幕。
- `size` 使用 `uint`；默认 Win7 风格高度为 40。
- `plugin-ids` 中每个 ID 都必须在 `/plugins` 下有同名定义。
- 必需的插件为 `whiskermenu`、`tasklist`、`separator`、`systray`、
  `clock`、`showdesktop`。
- `/etc/xdg/autostart/ezhou-ensure-panel.desktop` 必须在 XFCE 中运行，
  并且只能补缺失插件，不能重复添加，也不能在失败后永久写入“已完成”标记。

### 运行时诊断

登录 Live 桌面后，在终端执行：

```bash
pgrep -a xfce4-panel
xfconf-query -c xfce4-panel -p /panels
xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids
xfconf-query -c xfce4-panel -l
```

若 `/panels/panel-1/plugin-ids` 不存在，但壁纸正常，优先检查 XML 层级，
不要先改桌面环境或壁纸配置。

## 二、启动菜单背景

启动菜单按引导方式使用不同尺寸：

| 文件 | 尺寸 | 使用者 |
|---|---:|---|
| `overlay/includes.binary/isolinux/splash.png` | 640×480 | BIOS / isolinux VESA |
| `overlay/includes.binary/isolinux/splash800x600.png` | 800×600 | GRUB live theme |
| `overlay/includes.binary/boot/grub/splash.png` | 2048×1152 | 备用 GRUB 背景 |
| Plymouth 主题图 | 1920×1080 | 内核启动动画 |

不要把 1920×1080 或 2048×1152 的桌面图直接命名为 isolinux 的
`splash.png`。VESA 菜单在部分固件和虚拟机中会拒绝大图，最终表现为
黑底文字菜单。品牌 Logo 应放在画面上半区，菜单文字区域保持深色和低干扰。

`tests/test_boot_background.sh` 会直接读取 PNG 宽高，并验证两个启动菜单
资产的尺寸。

## 三、必须运行的测试

```bash
sh tests/test_panel_config.sh
sh tests/test_ensure_panel.sh
sh tests/test_boot_background.sh
sh tests/test_installer_branding.sh
sh tests/test_installer_access.sh
```

其中：

- `test_panel_config.sh` 解析 XML，验证 `/panels/panel-1`、底部位置、
  `double` 类型及所有插件引用。
- `test_ensure_panel.sh` 验证完整面板不被修改，缺失 Whisker 时只补缺失项。
- `test_boot_background.sh` 验证启动菜单图尺寸。

ISO 构建完成后，`verify.sh` 会从 squashfs 中提取实际面板配置，再次运行
`test_panel_config.sh`。因此不能只靠源码测试，已构建的镜像内容也会被检查。

## 四、发布前验收

1. GitHub Actions 的 `Build ISO` 和 `Verify ISO contents` 都成功。
2. 用新版本 ISO 启动虚拟机，确认底部面板出现。
3. 点击左下角品牌圆球，Whisker 开始菜单必须展开。
4. 重启一次，确认面板仍能正常恢复。
5. 分别测试 BIOS 与 EFI 启动，确认启动菜单背景不是黑底。

若桌面有壁纸和图标但没有面板，先查看 `/panels/panel-1`；若启动菜单是
黑底文字，先核对 isolinux PNG 是否是 640×480。
