output "scaler_job_name" {
  description = "Name of the scaler Cloud Run job."
  value       = google_cloud_run_v2_job.scaler.name
}

output "scaler_job_id" {
  description = "Id of the scaler Cloud Run job (projects/<project>/locations/<region>/jobs/<name>)."
  value       = google_cloud_run_v2_job.scaler.id
}

output "cleaner_job_name" {
  description = "Name of the cleaner Cloud Run job."
  value       = google_cloud_run_v2_job.cleaner.name
}

output "cleaner_job_id" {
  description = "Id of the cleaner Cloud Run job (projects/<project>/locations/<region>/jobs/<name>)."
  value       = google_cloud_run_v2_job.cleaner.id
}
