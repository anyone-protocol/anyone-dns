variable "commit_sha" {
  type        = string
  description = "The git commit SHA to use for the runtime image tag"
  default     = "8658b53f3d0cd3889a2a3c2c2abf66e6a122ae80" // master
}
variable "anyone_client_tag" {
  type        = string
  description = "The anyone client container image tag to deploy for the anyone-dns stage relay task"
  default     = "631f3c9805513000a13113e8b48b6b4ce262689b" // v0.4.11.0-beta
}

job "anyone-dns-stage" {
  datacenters = ["ator-fin"]
  type = "service"
  namespace = "stage-services"

  constraint {
    attribute = "${meta.pool}"
    value = "stage"
  }

  group "anyone-dns-stage-group" {
    count = 1

    network {
      mode = "bridge"
      port "hsport" {
        static = 80 # TODO -> does this need to be static?
      }
      port "dnsport" {
        host_network = "wireguard"
      }
    }

    task "anyone-dns-stage-task" {
      driver = "docker"

      config {
        image = "ghcr.io/anyone-protocol/anyone-dns:${VERSION}"
        ports = ["dnsport"] # TODO -> do we need this?
        volumes = ["local/default-anyone-hosts:/usr/src/app/default-anyone-hosts"]
      }

      env {
        VERSION = var.commit_sha
        PORT = "${NOMAD_PORT_dnsport}"
        DEFAULT_MAPPINGS_PATH = "/usr/src/app/default-anyone-hosts"
        DB_NAME = "uns_indexer"
      }

      consul {}

      vault { role = "any1-nomad-workloads-controller" }

      template {
        change_mode = "noop"
        data = <<-EOF
        dns-stage-1.anyone.anyone hnsywhyh3zvvqzkmum7b3fxueii3bueeqjbwkfpngcqktxmubedrf5yd.anyone
        dns-stage-2.anyone.anyone xxfuq2xfwq7vxgadwywmtmfzeyk5j2oxhjhbn3onaq5h7yp7e3tpmkqd.anyone
        dns-stage-3.anyone.anyone xvtw2foswsovdutimyjo66zy3k26uehfcwdgrakut43cw4fto2djo2qd.anyone
        dns-live-1.anyone.anyone gadmrvl67444hgzrhsnhzknxaimfnzp6az3wq4d2j7hrf7th34elrrad.anyone
        dns-live-2.anyone.anyone kjlkfrfxquevo64qv4gssl3t52tiuay2muj7u4rox4llxboj4c4ypcid.anyone
        dns-live-3.anyone.anyone jntoblprbfgcpldwuzobmzsdjs6mtwtr3dtn3mtgdjnk6j7x2frcabad.anyone
        EOF
        destination = "local/default-anyone-hosts"
      }

      template {
        data = <<-EOH
        {{- range service "uns-record-indexer-postgres-stage" }}
        DB_HOST="{{ .Address }}"
        DB_PORT="{{ .Port }}"
        {{- end }}
        EOH
        destination = "local/db.env"
        env         = true
      }

      template {
        data = <<-EOF
        {{- with secret "kv/stage-services/anyone-dns-stage" }}
        DB_USER="{{ .Data.data.DB_USER }}"
        DB_PASS="{{ .Data.data.DB_PASS }}"
        HIDDEN_SERVICE_HOSTNAME="{{ .Data.data.ANYONE_DNS_1_HS_HOSTNAME }}"
        HIDDEN_SERVICE_PUBLIC_KEY="{{ .Data.data.ANYONE_DNS_1_HS_ED25519_PUBLIC_KEY_BASE64 }}"
        HIDDEN_SERVICE_SECRET_KEY="{{ .Data.data.ANYONE_DNS_1_HS_ED25519_SECRET_KEY_BASE64 }}"
        {{- end }}
        EOF
        destination = "secrets/config.env"
        env = true
      }

      resources {
        cpu = 512
        memory = 512
      }
    }

    task "anyone-dns-stage-relay-task" {
      driver = "docker"

      config {
        image = "ghcr.io/anyone-protocol/ator-protocol-dev-amd64:${var.anyone_client_tag}"
        volumes = [
          "local/anonrc:/etc/anon/anonrc",
          "secrets/hidden-service:/var/lib/anon/anyone-dns"
        ]
        ports = ["hsport"] # TODO -> do we need this?
      }

      template {
        change_mode = "noop"
        data = <<-EOF
        User anond
        Nickname AnyoneDNSStage
        AgreeToTerms 1
        SocksPort 0
        HiddenServiceDir /var/lib/anon/anyone-dns
        HiddenServicePort {{ env `NOMAD_PORT_hsport` }} localhost:{{ env `NOMAD_PORT_dnsport` }}
        DataDirectory /var/lib/anon
        Log info-err stdout
        ConfluxEnabled 0
        EOF
        destination = "local/anonrc"
      }

      consul {}

      vault { role = "any1-nomad-workloads-controller" }

      template {
        change_mode = "noop"
        data = "{{- with secret `kv/stage-services/anyone-dns-stage` }}{{ .Data.data.ANYONE_DNS_1_HS_HOSTNAME }}{{- end }}"
        destination = "/secrets/hidden-service/hostname"
      }

      template {
        change_mode = "noop"
        data = "{{- with secret `kv/stage-services/anyone-dns-stage` }}{{ base64Decode .Data.data.ANYONE_DNS_1_HS_ED25519_PUBLIC_KEY_BASE64 }}{{- end }}"
        destination = "/secrets/hidden-service/hs_ed25519_public_key"
      }

      template {
        change_mode = "noop"
        data = "{{- with secret `kv/stage-services/anyone-dns-stage` }}{{ base64Decode .Data.data.ANYONE_DNS_1_HS_ED25519_SECRET_KEY_BASE64 }}{{- end }}"
        destination = "/secrets/hidden-service/hs_ed25519_secret_key"
      }

      resources {
        cpu = 1024
        memory = 1024
      }
    }

    service {
      name = "dns-service-stage"
      port = "dnsport"
      tags = [
        "logging",
        "traefik-ec.enable=true",
        "traefik-ec.http.routers.dns-stage.rule=Host(`dns-stage.ec.anyone.tech`)",
        "traefik-ec.http.routers.dns-stage.entrypoints=https",
        "traefik-ec.http.routers.dns-stage.tls=true",
        "traefik-ec.http.routers.dns-stage.tls.certresolver=anyoneresolver",
        "traefik-ec.http.routers.dns-stage.middlewares=dns-stage-ratelimit",
        "traefik-ec.http.middlewares.dns-stage-ratelimit.ratelimit.average=100"
      ]
      check {
        name = "Anyone DNS stage service check"
        type = "http"
        path = "/"
        interval = "10s"
        timeout = "10s"
        address_mode = "alloc"
        check_restart {
          limit = 10
          grace = "30s"
        }
      }
    }
  }
}
