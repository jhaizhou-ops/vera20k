#!/usr/bin/env bash
# Sign an unsigned HAP with hap-sign-tool (DevEco's), then verify it.
#   bash ohos/tools/sign_hap.sh <...-unsigned.hap>   -> the same path, -signed.hap
# The signing material stays outside the repository and is never printed:
#   OHOS_SIGN_KEYSTORE   the .p12 keystore
#   OHOS_SIGN_PASSWORD   a file holding its password (keystore and key)
#   OHOS_SIGN_ALIAS      the key alias
#   OHOS_SIGN_CERT       the app certificate (.cer)
#   OHOS_SIGN_PROFILE    the signed provisioning profile (.p7b) for this bundle
set -euo pipefail
in="$1"
out="${in/-unsigned.hap/-signed.hap}"
[ "$out" != "$in" ] || { echo "input must end in -unsigned.hap" >&2; exit 2; }
[ -e "$out" ] && { echo "$out exists; signed builds are never overwritten" >&2; exit 1; }
for v in OHOS_SIGN_KEYSTORE OHOS_SIGN_PASSWORD OHOS_SIGN_ALIAS OHOS_SIGN_CERT OHOS_SIGN_PROFILE; do
  [ -n "${!v:-}" ] || { echo "$v is not set" >&2; exit 2; }
done
D="${DEVECO_HOME:-/c/Program Files/Huawei/DevEco Studio}"
pw="$(tr -d '\r\n' < "$OHOS_SIGN_PASSWORD")"
tool="$D/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar"
"$D/jbr/bin/java" -jar "$tool" sign-app \
  -mode localSign -keyAlias "$OHOS_SIGN_ALIAS" -signAlg SHA256withECDSA \
  -keystoreFile "$OHOS_SIGN_KEYSTORE" -keystorePwd "$pw" -keyPwd "$pw" \
  -appCertFile "$OHOS_SIGN_CERT" -profileFile "$OHOS_SIGN_PROFILE" -profileSigned 1 \
  -inFile "$in" -outFile "$out" >/dev/null
"$D/jbr/bin/java" -jar "$tool" verify-app \
  -inFile "$out" -outCertChain "${out%.hap}.cer" -outProfile "${out%.hap}.p7b" | tail -2
rm -f "${out%.hap}.cer" "${out%.hap}.p7b"
sha256sum "$out"
echo "signed: $out"
