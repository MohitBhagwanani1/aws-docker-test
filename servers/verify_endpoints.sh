set -uo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

ALB_DNS="${1:?Usage: $0 <ALB_DNS>}"

AWS_REGION="${AWS_REGION:-us-east-1}"

PASS=0
FAIL=0
TOTAL=0

check_endpoint() {
  local description="$1"
  local url="$2"
  local expected_code="${3:-200}"
  TOTAL=$((TOTAL + 1))

  printf "  %-55s" "${description}"

  HTTP_CODE=$(curl -s -o /tmp/verify_response.txt -w "%{http_code}" --max-time 10 "$url" 2>/dev/null || echo "000")
  BODY=$(cat /tmp/verify_response.txt 2>/dev/null || echo "")

  if [ "$HTTP_CODE" -eq "$expected_code" ]; then
    echo -e "${GREEN}PASS${NC} (HTTP ${HTTP_CODE})"
    [ -n "$BODY" ] && echo "    → Response: ${BODY:0:120}"
    PASS=$((PASS + 1))
  else
    echo -e "${RED}FAIL${NC} (HTTP ${HTTP_CODE}, expected ${expected_code})"
    [ -n "$BODY" ] && echo "    → Response: ${BODY:0:120}"
    FAIL=$((FAIL + 1))
  fi
}

echo ""
echo -e "${CYAN}╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║     DevOps Assessment — Endpoint Verification           ║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[1/4] ECR Repository Verification${NC}"

for REPO in service1 service2; do
  TOTAL=$((TOTAL + 1))
  printf "  %-55s" "ECR repo '${REPO}' exists with images"
  REPO_URI=$(aws ecr describe-repositories --repository-names "$REPO" \
    --query 'repositories[0].repositoryUri' --output text --region "$AWS_REGION" 2>/dev/null)
  if [ -n "$REPO_URI" ] && [ "$REPO_URI" != "None" ]; then
    IMAGE_COUNT=$(aws ecr list-images --repository-name "$REPO" \
      --query 'length(imageIds)' --output text --region "$AWS_REGION" 2>/dev/null || echo "0")
    echo -e "${GREEN}PASS${NC} (${IMAGE_COUNT} image(s))"
    echo "    → URI: ${REPO_URI}"
    PASS=$((PASS + 1))
  else
    echo -e "${RED}FAIL${NC} (repository not found)"
    FAIL=$((FAIL + 1))
  fi
done
echo ""

echo -e "${YELLOW}[2/4] ALB Path-Based Routing${NC}"

check_endpoint "ALB → /service1" "http://${ALB_DNS}/service1"
check_endpoint "ALB → /service2" "http://${ALB_DNS}/service2"
echo ""

echo -e "${YELLOW}[3/4] ALB Default Route & Unmatched Paths${NC}"

check_endpoint "ALB → Default route returns 404" "http://${ALB_DNS}/" "404"
echo ""

echo -e "${YELLOW}[4/4] Response Content Validation${NC}"

for ROUTE in service1 service2; do
  TOTAL=$((TOTAL + 1))
  printf "  %-55s" "ALB /${ROUTE} returns correct JSON"
  BODY=$(curl -s --max-time 10 "http://${ALB_DNS}/${ROUTE}" 2>/dev/null || echo "")
  if echo "$BODY" | grep -qi "Hello from Service"; then
    echo -e "${GREEN}PASS${NC}"
    echo "    → ${BODY:0:120}"
    PASS=$((PASS + 1))
  else
    echo -e "${RED}FAIL${NC}"
    echo "    → Got: ${BODY:0:120}"
    FAIL=$((FAIL + 1))
  fi
done
echo ""

echo -e "${YELLOW}[Info] ECR Repository Details${NC}"
echo "  Service1: $(aws ecr describe-repositories --repository-names service1 --query 'repositories[0].repositoryUri' --output text --region "$AWS_REGION" 2>/dev/null)"
echo "  Service2: $(aws ecr describe-repositories --repository-names service2 --query 'repositories[0].repositoryUri' --output text --region "$AWS_REGION" 2>/dev/null)"
echo ""

echo -e "${CYAN}══════════════════════════════════════════════════════════${NC}"
echo -e "  Results: ${GREEN}${PASS} passed${NC} / ${RED}${FAIL} failed${NC} / ${TOTAL} total"
echo -e "${CYAN}══════════════════════════════════════════════════════════${NC}"

if [ "$FAIL" -gt 0 ]; then
  echo -e "  ${RED}✗ FAILED: ${FAIL} check(s) did not pass.${NC}"
  echo ""
  exit 1
else
  echo -e "  ${GREEN}✓ SUCCESS: All checks passed!${NC}"
  echo ""
  exit 0
fi
