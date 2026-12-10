# staging: mirrors prod sizing so performance issues show up before release.
lambda_memory_mb            = 256
lambda_reserved_concurrency = -1
log_retention_days          = 7
api_throttle_rate_limit     = 10
api_throttle_burst_limit    = 20
dynamodb_pitr_enabled       = false
latency_p95_threshold_ms    = 1000
