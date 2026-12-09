/*
 * Licensed to the Apache Software Foundation (ASF) under one
 * or more contributor license agreements.  See the NOTICE file
 * distributed with this work for additional information
 * regarding copyright ownership.  The ASF licenses this file
 * to you under the Apache License, Version 2.0 (the
 * "License"); you may not use this file except in compliance
 * with the License.  You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package test

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

import (
	"github.com/stretchr/testify/require"
)

type adminAPIEnvelope struct {
	Code string          `json:"code"`
	Data json.RawMessage `json:"data"`
}

func envOrDefault(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

func adminDo(t *testing.T, client *http.Client, method, endpoint string, body []byte, headers map[string]string) adminAPIEnvelope {
	t.Helper()
	var reader io.Reader
	if body != nil {
		reader = bytes.NewReader(body)
	}
	req, err := http.NewRequest(method, endpoint, reader)
	require.NoError(t, err)
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := client.Do(req)
	require.NoError(t, err)
	defer func() { _ = resp.Body.Close() }()

	raw, err := io.ReadAll(resp.Body)
	require.NoError(t, err)
	require.Equal(t, http.StatusOK, resp.StatusCode, "unexpected HTTP status for %s %s: %s", method, endpoint, string(raw))

	var envelope adminAPIEnvelope
	require.NoError(t, json.Unmarshal(raw, &envelope), "decode admin response from %s %s: %s", method, endpoint, string(raw))
	return envelope
}

func TestAdminHTTPToDubboEndToEnd(t *testing.T) {
	adminBase := strings.TrimRight(envOrDefault("ADMIN_BASE_URL", "http://127.0.0.1:8081"), "/")
	gatewayBase := strings.TrimRight(envOrDefault("PIXIU_GATEWAY_URL", "http://127.0.0.1:8888"), "/")
	username := envOrDefault("ADMIN_USER", "admin")
	password := envOrDefault("ADMIN_PASS", "pixiuadmin")

	routeYAMLPath := envOrDefault("ROUTE_BINDING_PATH", filepath.Join("..", "route-binding.yaml"))
	routeYAML, err := os.ReadFile(routeYAMLPath)
	require.NoError(t, err)

	client := &http.Client{Timeout: 10 * time.Second}

	loginForm := url.Values{"username": {username}, "password": {password}}.Encode()
	loginResp := adminDo(t, client, http.MethodPost, adminBase+"/login", []byte(loginForm), map[string]string{
		"Content-Type": "application/x-www-form-urlencoded",
	})
	require.Equal(t, "10001", loginResp.Code, "admin login failed: %s", string(loginResp.Data))

	var loginData struct {
		Token string `json:"token"`
	}
	require.NoError(t, json.Unmarshal(loginResp.Data, &loginData))
	require.NotEmpty(t, loginData.Token)

	authHeaders := map[string]string{"token": loginData.Token}
	yamlHeaders := map[string]string{"token": loginData.Token, "Content-Type": "application/yaml"}

	var lastXDSStatus string
	require.Eventually(t, func() bool {
		req, reqErr := http.NewRequest(http.MethodGet, adminBase+"/config/api/xds/status", nil)
		if reqErr != nil {
			lastXDSStatus = reqErr.Error()
			return false
		}
		for k, v := range authHeaders {
			req.Header.Set(k, v)
		}
		resp, doErr := client.Do(req)
		if doErr != nil {
			lastXDSStatus = doErr.Error()
			return false
		}
		defer func() { _ = resp.Body.Close() }()
		raw, readErr := io.ReadAll(resp.Body)
		if readErr != nil {
			lastXDSStatus = readErr.Error()
			return false
		}
		lastXDSStatus = string(raw)
		if resp.StatusCode != http.StatusOK {
			return false
		}
		var envelope adminAPIEnvelope
		if unmarshalErr := json.Unmarshal(raw, &envelope); unmarshalErr != nil {
			return false
		}
		if envelope.Code != "10001" {
			return false
		}
		var xdsStatus struct {
			Listening bool `json:"listening"`
			Ready     bool `json:"ready"`
			Degraded  bool `json:"degraded"`
		}
		if unmarshalErr := json.Unmarshal(envelope.Data, &xdsStatus); unmarshalErr != nil {
			return false
		}
		return xdsStatus.Listening && xdsStatus.Ready && !xdsStatus.Degraded
	}, 20*time.Second, 500*time.Millisecond, "xDS status never became listening, ready, and non-degraded; last status=%s", lastXDSStatus)

	validateResp := adminDo(t, client, http.MethodPost, adminBase+"/config/api/route/validate", routeYAML, yamlHeaders)
	require.Equal(t, "10001", validateResp.Code, "validate failed: %s", string(validateResp.Data))
	var validation struct {
		Valid bool `json:"valid"`
	}
	require.NoError(t, json.Unmarshal(validateResp.Data, &validation))
	require.True(t, validation.Valid)

	previewResp := adminDo(t, client, http.MethodPost, adminBase+"/config/api/route/preview", routeYAML, yamlHeaders)
	require.Equal(t, "10001", previewResp.Code, "preview failed: %s", string(previewResp.Data))
	var preview struct {
		YAML string `json:"yaml"`
	}
	require.NoError(t, json.Unmarshal(previewResp.Data, &preview))
	require.Contains(t, preview.YAML, "/api/v1/users/:id")
	require.Contains(t, preview.YAML, "UserProvider")

	detailResp := adminDo(t, client, http.MethodGet, adminBase+"/config/api/route/detail?name=user-get", nil, authHeaders)
	if detailResp.Code == "10001" {
		updateResp := adminDo(t, client, http.MethodPut, adminBase+"/config/api/route?name=user-get", routeYAML, yamlHeaders)
		require.Equal(t, "10001", updateResp.Code, "update draft failed: %s", string(updateResp.Data))
	} else {
		createResp := adminDo(t, client, http.MethodPost, adminBase+"/config/api/route", routeYAML, yamlHeaders)
		require.Equal(t, "10001", createResp.Code, "create draft failed: %s", string(createResp.Data))
	}

	diffResp := adminDo(t, client, http.MethodGet, adminBase+"/config/api/route/diff?name=user-get", nil, authHeaders)
	require.Equal(t, "10001", diffResp.Code, "diff failed: %s", string(diffResp.Data))

	publishResp := adminDo(t, client, http.MethodPut, adminBase+"/config/api/route/publish?name=user-get", nil, authHeaders)
	require.Equal(t, "10001", publishResp.Code, "publish failed: %s", string(publishResp.Data))

	historyResp := adminDo(t, client, http.MethodGet, adminBase+"/config/api/route/history?name=user-get", nil, authHeaders)
	require.Equal(t, "10001", historyResp.Code)
	var historyEntries []json.RawMessage
	require.NoError(t, json.Unmarshal(historyResp.Data, &historyEntries))
	require.NotEmpty(t, historyEntries)

	var gatewayBody string
	require.Eventually(t, func() bool {
		resp, reqErr := client.Get(gatewayBase + "/api/v1/users/42")
		if reqErr != nil {
			return false
		}
		defer func() { _ = resp.Body.Close() }()
		if resp.StatusCode != http.StatusOK {
			return false
		}
		raw, readErr := io.ReadAll(resp.Body)
		if readErr != nil {
			return false
		}
		gatewayBody = string(raw)
		return strings.Contains(gatewayBody, "pixiu-demo-user-42")
	}, 20*time.Second, 500*time.Millisecond, "gateway never returned expected Dubbo response, last body=%q", gatewayBody)

	var payload map[string]any
	require.NoError(t, json.Unmarshal([]byte(gatewayBody), &payload))
	require.Equal(t, "42", payload["id"])
	require.Equal(t, "pixiu-demo-user-42", payload["name"])
	require.Equal(t, "UserProvider", payload["application"])
	require.Equal(t, "stable", payload["group"])
	require.Equal(t, "1.0.0", payload["version"])
}
