# prod: more memory (= more CPU), PITR backups, longer retention, tighter alarm.
lambda_memory_mb            = 256
lambda_reserved_concurrency = -1
log_retention_days          = 30
api_throttle_rate_limit     = 20
api_throttle_burst_limit    = 40
dynamodb_pitr_enabled       = true
latency_p95_threshold_ms    = 800
