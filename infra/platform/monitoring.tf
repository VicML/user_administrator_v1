locals {
  cloud_run_service_name = "user-admin-${var.environment}"
  monitoring_resource_filter = join(" AND ", [
    "resource.type = \"cloud_run_revision\"",
    "resource.labels.service_name = \"${local.cloud_run_service_name}\"",
    "resource.labels.location = \"${var.region}\"",
  ])
  monitoring_dashboard = {
    displayName = "User Administration API ${var.environment}"
    gridLayout = {
      columns = "2"
      widgets = [
        {
          title = "Requests per second"
          xyChart = {
            dataSets = [{
              plotType   = "LINE"
              targetAxis = "Y1"
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "${local.monitoring_resource_filter} AND metric.type = \"run.googleapis.com/request_count\""
                  aggregation = {
                    alignmentPeriod  = "60s"
                    perSeriesAligner = "ALIGN_RATE"
                  }
                }
              }
            }]
            yAxis = { label = "requests/s", scale = "LINEAR" }
          }
        },
        {
          title = "P95 request latency"
          xyChart = {
            dataSets = [{
              plotType   = "LINE"
              targetAxis = "Y1"
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "${local.monitoring_resource_filter} AND metric.type = \"run.googleapis.com/request_latencies\""
                  aggregation = {
                    alignmentPeriod  = "60s"
                    perSeriesAligner = "ALIGN_PERCENTILE_95"
                  }
                }
              }
            }]
            yAxis = { label = "milliseconds", scale = "LINEAR" }
          }
        },
      ]
    }
  }
}

resource "google_monitoring_alert_policy" "api_5xx" {
  project               = var.project_id
  display_name          = "${local.cloud_run_service_name}: elevated 5xx responses"
  combiner              = "OR"
  notification_channels = var.notification_channels
  enabled               = true
  user_labels           = local.common_labels
  documentation {
    content   = "Cloud Run returned at least ${var.alert_5xx_threshold} 5xx responses in five minutes. Check the service logs and revision health."
    mime_type = "text/markdown"
  }

  conditions {
    display_name = "5xx responses in five minutes"
    condition_threshold {
      filter          = "${local.monitoring_resource_filter} AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.alert_5xx_threshold
      duration        = "300s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }
}

resource "google_monitoring_alert_policy" "api_p95_latency" {
  project               = var.project_id
  display_name          = "${local.cloud_run_service_name}: high p95 latency"
  combiner              = "OR"
  notification_channels = var.notification_channels
  enabled               = true
  user_labels           = local.common_labels
  documentation {
    content   = "Cloud Run p95 request latency exceeded ${var.alert_p95_latency_milliseconds} milliseconds for five minutes. Check latency by route in structured logs and inspect Firestore/API dependencies."
    mime_type = "text/markdown"
  }

  conditions {
    display_name = "p95 request latency over threshold"
    condition_threshold {
      filter          = "${local.monitoring_resource_filter} AND metric.type = \"run.googleapis.com/request_latencies\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.alert_p95_latency_milliseconds
      duration        = "300s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_PERCENTILE_95"
        cross_series_reducer = "REDUCE_MAX"
      }
    }
  }
}

resource "google_monitoring_dashboard" "api" {
  project        = var.project_id
  dashboard_json = jsonencode(local.monitoring_dashboard)
}
