#!/usr/bin/env bash
#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/docker-compose.yml"

for _ in $(seq 1 60); do
  if curl -fsS http://127.0.0.1:2379/health >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

if ! curl -fsS http://127.0.0.1:2379/health >/dev/null 2>&1; then
  echo "etcd did not become ready on 127.0.0.1:2379" >&2
  exit 1
fi

for _ in $(seq 1 60); do
  if docker compose -f "$COMPOSE_FILE" exec -T mysql \
    mysqladmin ping -h 127.0.0.1 -uroot -proot_password --silent >/dev/null 2>&1; then
    if docker compose -f "$COMPOSE_FILE" exec -T mysql \
      mysql -h 127.0.0.1 -uroot -proot_password -e "SELECT 1 FROM pixiu.pixiu_user LIMIT 1;" >/dev/null 2>&1; then
      echo "etcd and MySQL are ready"
      exit 0
    fi
  fi
  sleep 2
done

echo "MySQL did not become ready with pixiu schema" >&2
exit 1
