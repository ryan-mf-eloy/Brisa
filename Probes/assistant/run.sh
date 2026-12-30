build || exit 1
# The real Codex, with an account that does not exist.
npm install -g @openai/codex > out/npm.log 2>&1; which codex; codex --version
mkdir -p out/codexhome; export CODEX_HOME="$HOME/codex-of-the-test"; mkdir -p "$CODEX_HOME"
python3 - "$CODEX_HOME" <<'P'
import json,base64,time,sys
b=lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip('=')
claims={'email':'test@example.com','exp':int(time.time())+86400*9,'https://api.openai.com/auth':{'chatgpt_plan_type':'plus','chatgpt_user_id':'user-1','chatgpt_account_id':'acc-1','user_id':'user-1'}}
jwt=b({'alg':'none','typ':'JWT'})+'.'+b(claims)+'.sig'
json.dump({'auth_mode':'chatgpt','OPENAI_API_KEY':None,'tokens':{'id_token':jwt,'access_token':jwt,'refresh_token':'r','account_id':'acc-1'},'last_refresh':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime())},open(sys.argv[1]+'/auth.json','w'))
P
codex login status
export TEST_RUNNER_CODEX_HOME="$CODEX_HOME" TEST_RUNNER_BRISA_CODEX="$(which codex)"
tests BrisaTests/TalkTests BrisaTests/ServiceTests BrisaTests/MacIntegrationTests/testAssistantReadsWithoutAddressesOrNames BrisaUITests/AssistantFlowTests BrisaUITests/NavigationTests
grep -E "Models of Codex|Codex said" out/tests.log
