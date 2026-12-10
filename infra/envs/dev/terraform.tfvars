# dev: smallest footprint, short log retention, loose latency alarm.
lambda_memory_mb            = 128
lambda_reserved_concurrency = -1
log_retention_days          = 3
api_throttle_rate_limit     = 5
api_throttle_burst_limit    = 10
dynamodb_pitr_enabled       = false
latency_p95_threshold_ms    = 2000
