resource "google_project" "pogo_utils" {
  name       = "pogo-utils"
  project_id = "pogo-utils"
  org_id     = data.google_organization.main.org_id
}

resource "google_project_service" "pogo_utils_drive" {
  project = google_project.pogo_utils.project_id
  service = "drive.googleapis.com"
}

output "pogo_utils_oauth_setup" {
  description = "Console steps for the pogo-utils Google Drive OAuth client, which have no API."
  value       = <<-EOT

    1. Consent screen, user type EXTERNAL, app name "pogo-utils", authorised domain pogo-utils.com:
       https://console.cloud.google.com/auth/overview?project=${google_project.pogo_utils.project_id}

    2. Add scope https://www.googleapis.com/auth/drive.appdata
       It is non-sensitive, so publishing needs no verification unless a logo is uploaded.

    3. Branding: set the home page https://pogo-utils.com and a privacy policy link, which publishing
       requires. Leave the logo out, since one forces verification:
       https://console.cloud.google.com/auth/branding?project=${google_project.pogo_utils.project_id}

    4. Publish the app (Audience, "Publish app") so accounts other than the test users can sign in:
       https://console.cloud.google.com/auth/audience?project=${google_project.pogo_utils.project_id}

    5. OAuth client ID, application type "Web application", JavaScript origins
       https://pogo-utils.com and http://localhost:8000:
       https://console.cloud.google.com/auth/clients?project=${google_project.pogo_utils.project_id}

    6. Put the client ID in CLIENT_ID in pogo-utils' src/drive-client.ts. Discard the client secret.

  EOT
}
