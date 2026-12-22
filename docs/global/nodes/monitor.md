# Dockerfile.monitor

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | 轻量系统监控件（**进精简版 devbox-ssh**，需求方确认"它也不大"） |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 状态 | 待需求方核对清单 |

## 装什么
- htop、iftop、iotop、atop、nmon、sysstat(sar)、ncdu、lsof、psmisc
