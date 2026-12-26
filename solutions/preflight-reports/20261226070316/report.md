# preflight 报告

- schema: report/v1
- trace: preflight-20261226070316-44ff
- target: solution=preflight host=86aa74349b83
- summary: total=8 pass=8 fail=0 skip=0 verdict=PASSED

| id | name | status | detail | fix |
| --- | --- | --- | --- | --- |
| PF-01 | docker daemon 可达 | PASS | docker daemon 可达（server 28.4.0） |  |
| PF-02 | docker/compose 版本达标 | PASS | docker 28.4.0 ≥ 20.10；compose 2.40.3 ≥ 2.0.0 |  |
| PF-03 | 部署根目录可写 | PASS | 部署根可写: /work/solutions/gateway/.. |  |
| PF-04 | 磁盘余量达标 | PASS | 磁盘余量 1119713MB ≥ 2048MB |  |
| PF-05 | 配置端口未被占用 | PASS | 端口 8000 未被占用 |  |
| PF-06 | compose 插件存在 | PASS | compose 插件可用（2.40.3） |  |
| PF-07 | 报告输出链路 | PASS | 报告三份已产出：/work/solutions/gateway/../preflight-reports/20261226070316/report.yaml / /work/solutions/gateway/../preflight-reports/20261226070316/report.json / /work/solutions/gateway/../preflight-reports/20261226070316/report.md |  |
| PF-08 | 进程退出码符合 errors.yaml | PASS | 退出码映射就绪：PASSED → exit 0 | 核对 preflight 退出码映射与 contracts/errors.yaml |
