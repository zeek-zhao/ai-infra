# deploy 报告

- schema: report/v1
- trace: preflight-20261226070316-44ff
- target: solution=gateway host=86aa74349b83
- summary: total=6 pass=5 fail=1 skip=0 verdict=FAILED

| id | name | status | detail | fix |
| --- | --- | --- | --- | --- |
| PF | 部署前预检 | PASS | preflight 全部 PASS |  |
| RND | 声明渲染 | PASS | 幂等复验通过 |  |
| SNAP | pre-restore 快照 | PASS | /work/solutions/gateway/../backups/gateway/86aa74349b83/20261226-070317 |  |
| RUN | 拉起容器 | PASS | gateway |  |
| VERIFY | 自检探针 | FAIL | 探针失败: for i in $(seq 1 30); do curl -sk https://127.0.0.1:8000/ 2>/dev/null \| grep -q gateway && exit 0; sleep 1; done; exit 1 | 按探针输出修复后重试；回滚快照见报告 artifacts |
| ROLLBACK | 回滚 | PASS | 容器已停 + 快照已恢复 |  |
