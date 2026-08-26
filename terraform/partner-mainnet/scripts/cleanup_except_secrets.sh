# -------------------------------
# DELETE RUN-TIME RESOURCES
# -------------------------------

# Delete instances
gcloud compute instances delete multichain-mainnet-partner-0 --zone=europe-west1-b

# Delete instance templates
gcloud compute instance-templates delete multichain-partner-mainnet-0-20251110193225122400000001

# Delete URL maps
gcloud compute url-maps delete multichain-partner-mainnet-redirect-url-map-0
gcloud compute url-maps delete multichain-partner-mainnet-http-url-map-0

# Delete forwarding rules
gcloud compute forwarding-rules delete multichain-partner-mainnet-http-rule-0 --global
gcloud compute forwarding-rules delete multichain-partner-mainnet-https-rule-0 --global

# Delete target proxies
gcloud compute target-http-proxies delete multichain-partner-mainnet-http-target-proxy-0 --global
gcloud compute target-https-proxies delete multichain-partner-mainnet-https-target-proxy-0 --global

# Delete backend service
gcloud compute backend-services delete multichain-partner-mainnet-backend-service-0 --global

# Delete firewall rule
gcloud compute firewall-rules delete allow-multichain-healthcheck-access
gcloud compute firewall-rules delete allow-multichain-healthcheck
gcloud compute firewall-rules delete allow-ssh-from-iap-and-my-ip
gcloud compute firewall-rules delete allow-ssh-from-iap
gcloud compute firewall-rules delete allow-ssh-from-my-ip

# Delete global IP address
gcloud compute addresses delete multichain-partner-mainnet-0 --global

# Delete health check
gcloud compute health-checks delete multichain-mainnet-partner-healthcheck

# Delete managed SSL certificate
gcloud compute ssl-certificates delete multichain-partner-mainnet-ssl-0

# Delete project metadata
gcloud compute project-info remove-metadata --keys google-logging-enabled

# -------------------------------
# DELETE NETWORK RESOURCES
# -------------------------------

# Delete subnetwork first
gcloud compute networks subnets delete default --region=europe-west1

# Delete network
gcloud compute networks delete default

