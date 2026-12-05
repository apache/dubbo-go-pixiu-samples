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

package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"strconv"
	"strings"
)

import (
	"dubbo.apache.org/dubbo-go/v3/common/constant"
	"dubbo.apache.org/dubbo-go/v3/global"
	_ "dubbo.apache.org/dubbo-go/v3/imports"
	"dubbo.apache.org/dubbo-go/v3/protocol"
	registryconfig "dubbo.apache.org/dubbo-go/v3/registry"
	rpcserver "dubbo.apache.org/dubbo-go/v3/server"
)

const userServiceInterface = "com.example.UserService"

// UserProvider implements the demo Dubbo service invoked by Pixiu over generic RPC.
type UserProvider struct {
	application string
	group       string
	version     string
}

func (p *UserProvider) Reference() string {
	return userServiceInterface
}

func (p *UserProvider) GetUser(_ context.Context, id string) (map[string]any, error) {
	return map[string]any{
		"id":          id,
		"name":        "pixiu-demo-user-" + id,
		"application": p.application,
		"group":       p.group,
		"version":     p.version,
	}, nil
}

func envOrDefault(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

func envIntOrDefault(key string, fallback int) (int, error) {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return fallback, nil
	}
	port, err := strconv.Atoi(raw)
	if err != nil || port <= 0 {
		return 0, fmt.Errorf("invalid %s=%q", key, raw)
	}
	return port, nil
}

func main() {
	port, err := envIntOrDefault("DUBBO_PORT", 20000)
	if err != nil {
		log.Fatal(err)
	}
	etcdAddr := envOrDefault("DUBBO_ETCD_ADDRESS", "127.0.0.1:2379")
	appName := envOrDefault("DUBBO_APPLICATION", "UserProvider")
	group := envOrDefault("DUBBO_GROUP", "stable")
	version := envOrDefault("DUBBO_VERSION", "1.0.0")

	application := global.DefaultApplicationConfig()
	application.Name = appName

	srv, err := rpcserver.NewServer(
		rpcserver.SetServerApplication(application),
		rpcserver.WithServerProtocol(
			protocol.WithDubbo(),
			protocol.WithPort(port),
		),
		rpcserver.WithServerRegistry(
			registryconfig.WithEtcdV3(),
			registryconfig.WithID("demo-etcd"),
			registryconfig.WithAddress(etcdAddr),
			registryconfig.WithRegisterServiceAndInterface(),
		),
	)
	if err != nil {
		log.Fatalf("create dubbo server: %v", err)
	}

	serviceInfo := rpcserver.ServiceInfo{
		InterfaceName: userServiceInterface,
		ServiceType:   (*UserProvider)(nil),
		Methods: []rpcserver.MethodInfo{{
			Name: "GetUser",
			Type: constant.CallUnary,
			ReqInitFunc: func() any {
				return new(string)
			},
			MethodFunc: func(ctx context.Context, args []any, handler any) (any, error) {
				id, _ := args[0].(string)
				return handler.(*UserProvider).GetUser(ctx, id)
			},
		}},
	}

	provider := &UserProvider{
		application: appName,
		group:       group,
		version:     version,
	}
	if err := srv.Register(
		provider,
		&serviceInfo,
		rpcserver.WithInterface(userServiceInterface),
		rpcserver.WithGroup(group),
		rpcserver.WithVersion(version),
	); err != nil {
		log.Fatalf("register dubbo service: %v", err)
	}

	log.Printf("demo Dubbo provider %s (%s group=%s version=%s) listening on :%d, registry etcd://%s",
		appName, userServiceInterface, group, version, port, etcdAddr)
	if err := srv.Serve(); err != nil {
		log.Fatalf("serve dubbo provider: %v", err)
	}
}
