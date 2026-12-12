output "projects" {
  description = "All managed identities per project."
  value       = { for name, project in module.project : name => project.applications }
}
