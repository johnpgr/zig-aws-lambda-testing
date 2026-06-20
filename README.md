# Zig Lambda Runtime Testbed

Zig baseline for the Lambda runtime experiment. Builds a dynamically linked glibc
binary for Amazon Linux 2023 (`provided.al2023` on ARM64).

```sh
zig build
```

Default target: `aarch64-linux-gnu.2.34`. Output:

```text
zig-out/bin/bootstrap
zig-out/lambda.zip
```

Package for Lambda:

```sh
zig build package
```

Deploy to AWS (function name `zig-testbed`, region `sa-east-1`):

```sh
./deploy.sh
```
