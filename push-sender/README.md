# Order push sender

AWS Lambda `oishi-push-sender` (us-east-2). Runs every minute.

- Signs in as the push admin account, reads orders created since the last run, and sends an iPad alert for each new real order.
- Last-run time is stored in SSM parameter `/oishi/push/last_seen`.
- Sign-in details and the Apple push key are in Secrets Manager secret `oishi/push-sender` (never in this repo).
- Env var `PUBLISHABLE_KEY` is the backend's public publishable key.

Deploy: zip `index.mjs` and `package.json`, then `aws lambda update-function-code --function-name oishi-push-sender --zip-file fileb://fn.zip --region us-east-2`.
