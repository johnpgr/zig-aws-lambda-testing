#!/usr/bin/env bash
set -euo pipefail

FUNCTION_NAME="zig-testbed"
REGION="sa-east-1"

echo "[1/4] Building..."
zig build --release=small

echo "[2/4] Packaging..."
zig build package

echo "[3/4] Deploying..."
if aws lambda get-function --function-name "$FUNCTION_NAME" --region "$REGION" &>/dev/null; then
    echo "      Updating existing function $FUNCTION_NAME..."
    aws lambda update-function-code \
        --function-name "$FUNCTION_NAME" \
        --zip-file fileb://zig-out/lambda.zip \
        --region "$REGION" \
        --output text --query 'CodeSize' \
        | xargs -I{} echo "      Uploaded {} bytes"

    echo "[4/4] Waiting for update..."
    aws lambda wait function-updated \
        --function-name "$FUNCTION_NAME" \
        --region "$REGION"
else
    echo "      Function $FUNCTION_NAME does not exist. Attempting to create it..."
    ROLE_ARN=$(aws iam list-roles --query "Roles[?contains(AssumeRolePolicyDocument.Statement[].Principal.Service, 'lambda.amazonaws.com')].Arn" --output text | head -n 1 || true)
    if [ -z "$ROLE_ARN" ]; then
        echo "      Error: Could not find a suitable Lambda execution role."
        echo "      Please ensure you have an IAM role that trusts lambda.amazonaws.com."
        exit 1
    fi
    echo "      Using execution role: $ROLE_ARN"
    aws lambda create-function \
        --function-name "$FUNCTION_NAME" \
        --runtime "provided.al2023" \
        --role "$ROLE_ARN" \
        --handler "bootstrap" \
        --zip-file fileb://zig-out/lambda.zip \
        --architectures arm64 \
        --region "$REGION" >/dev/null

    echo "[4/4] Waiting for function to be active..."
    aws lambda wait function-active \
        --function-name "$FUNCTION_NAME" \
        --region "$REGION"
fi

echo "Done. Invoking..."
aws lambda invoke \
    --function-name "$FUNCTION_NAME" \
    --payload '{}' \
    --cli-binary-format raw-in-base64-out \
    --log-type Tail \
    --query 'LogResult' \
    --output text \
    --region "$REGION" \
    /tmp/out.json | base64 -d | grep -E "Init Duration|Duration|Billed"
cat /tmp/out.json

echo ""
echo "[5/5] Ensuring Function URL and public permissions..."
if ! aws lambda get-function-url-config --function-name "$FUNCTION_NAME" --region "$REGION" &>/dev/null; then
    echo "      Creating public Function URL..."
    aws lambda create-function-url-config \
        --function-name "$FUNCTION_NAME" \
        --auth-type NONE \
        --region "$REGION" >/dev/null
fi

aws lambda add-permission \
    --function-name "$FUNCTION_NAME" \
    --statement-id "FunctionURLAllowPublicAccess" \
    --action "lambda:InvokeFunctionUrl" \
    --principal "*" \
    --function-url-auth-type "NONE" \
    --region "$REGION" 2>/dev/null || true

aws lambda add-permission \
    --function-name "$FUNCTION_NAME" \
    --statement-id "FunctionURLAllowPublicInvoke" \
    --action "lambda:InvokeFunction" \
    --principal "*" \
    --region "$REGION" 2>/dev/null || true

FUNCTION_URL=$(aws lambda get-function-url-config --function-name "$FUNCTION_NAME" --region "$REGION" --query "FunctionUrl" --output text)
echo "--------------------------------------------------------"
echo "Deployment successful! Active Lambda Function URL:"
echo "      $FUNCTION_URL"
echo "--------------------------------------------------------"
