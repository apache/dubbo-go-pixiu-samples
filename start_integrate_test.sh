#!/bin/bash

#
#  Licensed to the Apache Software Foundation (ASF) under one or more
#  contributor license agreements.  See the NOTICE file distributed with
#  this work for additional information regarding copyright ownership.
#  The ASF licenses this file to You under the Apache License, Version 2.0
#  (the "License"); you may not use this file except in compliance with
#  the License.  You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
#  Unless required by applicable law or agreed to in writing, software
#  distributed under the License is distributed on an "AS IS" BASIS,
#  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#  See the License for the specific language governing permissions and
#  limitations under the License.
#

set -uo pipefail
unset TRAFFIC_V1_ADDR TRAFFIC_V2_ADDR TRAFFIC_V3_ADDR TRAFFIC_GATEWAY_URL PIXIU_CONFIG TEST_TAGS TEST_RUN

array=(
  "dubbogo/simple/body"
  "dubbogo/simple/jaeger"
  "dubbogo/simple/mix"
  "dubbogo/simple/proxy"
  "dubbogo/simple/query"
  "dubbogo/simple/uri"
  "dubbogo/simple/zookeeper"
  "dubbogo/simple/nacos"
  "dubbogo/simple/triple"
  "dubbogo/simple/direct"
  "dubbogo/simple/prometheus"
  "dubbogo/simple/traffic"
  "dubbogo/multi"
  # http
  "http/grpc"
  "http/simple"
  # https
  "https"
  # grpc proxy
  "grpc/deprecated"
  "grpc/reflection"
  # plugins
  "plugins/opa/embedded"
  "plugins/opa/server-mode"
  # ai
  "ai/kvcache/mock"
  "auth/saml"
  # admin
  "admin/http-to-dubbo"
)

for t in "${array[@]}"; do
  echo "::group::> start: $t"
  if bash ./integrate_test.sh "$t"; then
    result=0
  else
    result=$?
  fi
  if [ "$result" -eq 0 ] && [ "$t" = "dubbogo/simple/traffic" ]; then
    if PIXIU_CONFIG=header-conf.yaml TEST_TAGS="integration manual" TEST_RUN="^TestHeader" bash ./integrate_test.sh "$t"; then
      result=0
    else
      result=$?
    fi
  fi
  if [ "$result" -eq 0 ] && [ "$t" = "dubbogo/simple/traffic" ]; then
    if TRAFFIC_V1_ADDR=127.0.0.1:11315 TRAFFIC_V2_ADDR=127.0.0.1:11316 TRAFFIC_V3_ADDR=127.0.0.1:11317 TRAFFIC_GATEWAY_URL=http://127.0.0.1:18888 bash ./integrate_test.sh "$t"; then
      result=0
    else
      result=$?
    fi
  fi
  if [ "$result" -eq 0 ] && [ "$t" = "dubbogo/simple/traffic" ]; then
    if TRAFFIC_V1_ADDR=127.0.0.1:11315 TRAFFIC_V2_ADDR=127.0.0.1:11316 TRAFFIC_V3_ADDR=127.0.0.1:11317 TRAFFIC_GATEWAY_URL=http://127.0.0.1:18888 PIXIU_CONFIG=header-conf.yaml TEST_TAGS="integration manual" TEST_RUN="^TestHeader" bash ./integrate_test.sh "$t"; then
      result=0
    else
      result=$?
    fi
  fi
  echo "::endgroup::"
  if [ "$result" -ne 0 ]; then
    echo "[ERROR] failed: $t (exit code: $result)"
    exit "$result"
  fi
  echo "> ok: $t"
done

echo "> all tests passed."
