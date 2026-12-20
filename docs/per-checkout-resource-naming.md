# Per-checkout resource naming with `PROJECT_ROOT_HASH`

`PROJECT_ROOT_HASH` gives a project directory a stable, eight-character name
component. Use it when several checkouts share a Docker host, database server
or development environment. Two directories can have the same basename and
branch while keeping separate resources.

## Using mise

Define the hash in the root `mise.toml` before any variables that use it.

```toml
[env]
PROJECT_ROOT_HASH = "p{{ config_root | canonicalize | hash(algorithm='sha256', len=7) }}"
COMPOSE_PROJECT_NAME = "docker-compose-postgres-{{ env.PROJECT_ROOT_HASH }}"
```

The [mise template filters](https://mise.jdx.dev/templates.html) resolve the
path and compute the hash without invoking Git or a shell. The value is
available to mise tasks, daemons, activated shells and `mise exec` commands.
From anywhere in the checkout, run `mise exec -- printenv PROJECT_ROOT_HASH`.

See [Compose projects by checkout](../README.md#compose-projects-by-checkout)
for this repository's volume and port settings.

## Contract

1. Start with the project root of the file declaring the variable (`config_root`
   in mise). In this repository that is the directory containing the top-level
   `mise.toml`. In a monorepo, a nested configuration can define its own root.
2. Resolve the existing directory to its absolute physical path `P`. Resolve
   symlinks, `.` and `..`. Omit the trailing slash except for the filesystem
   root `/`. This contract covers UTF-8 paths on POSIX systems, including WSL.
3. Encode `P` as UTF-8. Preserve case, whitespace and Unicode characters exactly
   as returned by path resolution. Do not trim, normalize or append a newline.
4. Compute SHA-256 over those bytes. Take the first seven lowercase hexadecimal
   digits of the digest and prepend the lowercase ASCII letter `p`.

```text
PROJECT_ROOT_HASH = "p" + hex_lower(SHA-256(UTF-8(P)))[0:7]
```

The result is exactly eight ASCII characters matching `^p[0-9a-f]{7}$`.
A branch switch, a subdirectory or a symlink to the same directory gives
the same value. Moving a checkout normally changes it. Reusing an old path
reuses the token, even for a fresh clone.

## Design choices

- **Physical path.** A directory persists across branch switches and detached
  HEADs. A random ID would need storage. A Git worktree ID only has meaning
  within one repository. A path also works for copies with no Git metadata.
- **SHA-256 and lowercase hex.** Standard libraries and command-line tools can
  reproduce the result. Explicitly selecting the algorithm keeps the contract
  independent of mise defaults.
- **Leading `p`.** A letter makes the token usable on its own as an unquoted
  PostgreSQL identifier or a Kubernetes Service name. The prefix adds no
  randomness. For a 63-character DNS label, 55 characters remain for the
  rest of the name, including separators.
- **Seven hex digits.** The 28-bit suffix keeps the whole token short enough
  to type into a search. With ten checkouts, the chance of any two matching
  is about 1 in 5.96 million.
- **Variable name.** `PROJECT_ROOT_HASH` describes the input and keeps the
  convention independent of mise's `MISE_*` variables.

Choose separators and check length limits for the complete resource name.

| Use | Example |
| --- | --- |
| Compose project | `docker-compose-postgres-p8baa7ad` |
| PostgreSQL database on a shared server | `demo1_p8baa7ad` |
| Kubernetes namespace | `myapp-p8baa7ad` |
| Preview URL | `https://p8baa7ad.dev.example.com` |

Only the Compose project example is configured here. Each PostgreSQL container
has its own data directory, so the databases remain `demo1` and `demo2`.

## Collision probability

Count **distinct canonical paths** that share a Compose project name prefix
and a Docker daemon. If you have 1,000 repositories on your Mac and only ten
checkouts use the `docker-compose-postgres-` prefix, use ten in the table.
Include old paths if their volumes or other resources still exist.

Assuming independent uniform 28-bit prefixes, two different paths have a
1 in 268,435,456 chance of matching. With `n` paths, there are `n(n−1)/2`
pairs. The birthday problem gives the probability of **at least one** matching
pair in the set. For `N = 2^28` and `1 ≤ n ≤ N`,

```text
P(any collision) = 1 − ∏ (1 − k/N)    for k = 0, …, n−1
                 ≈ 1 − exp(−n(n−1)/(2N))
```

| Distinct paths | Chance of at least one collision |
| ---: | ---: |
| 10 | 0.0000168% |
| 100 | 0.001844% |
| 1,000 | 0.186% |
| 10,000 | 16.99% |
| 19,291 | ≈ 50% |

The risk is small for a handful of local checkouts. For a large shared
namespace, consider a longer suffix. Twelve hex digits (48 bits) reduce the
chance at 10,000 paths to about 0.0000178%. Changing the length changes
the contract and existing resource names.

**Identical paths always match.** Two agents mounting their checkouts at
`/workspace/app` get the same token, even on different machines. If they
share resources, include a distinct runner or developer ID in the resource
name. A longer hash cannot distinguish identical inputs.

Treat the token as a naming convention. It grants no access control and
doesn't reserve host ports. Where uniqueness is required, check resource
ownership before reuse or deletion and allocate a different name on conflict.

## Test vector

Hash the literal path below without a final newline. The directory need
not exist when testing the hashing step in isolation.

```text
P                 = /workspace/docker-compose-postgres
SHA-256           = 8baa7ad6de1cd13773da04793b374010a7d19fe4ad3f9f68eacdba6a518de24c
PROJECT_ROOT_HASH = p8baa7ad
```

## Reference implementations

These examples take the same canonical path `P`. For a live checkout, first
resolve the project root, for example with `pwd -P` from the root directory,
Python's `Path(root).resolve(strict=True)`, Node's `fs.realpathSync(root)` or
Java's `Path.of(root).toRealPath()`. A mise task can use `MISE_PROJECT_ROOT`
to locate the root. A plain shell or `mise exec` may leave that variable unset.

### Shell

```sh
P=/workspace/docker-compose-postgres
# macOS
printf 'p%s\n' "$(printf '%s' "$P" | shasum -a 256 | cut -c1-7)"
# Linux
printf 'p%s\n' "$(printf '%s' "$P" | sha256sum | cut -c1-7)"
```

### Python

```python
import hashlib

P = "/workspace/docker-compose-postgres"
print("p" + hashlib.sha256(P.encode("utf-8")).hexdigest()[:7])
```

### Node.js

```js
const { createHash } = require("node:crypto");

const P = "/workspace/docker-compose-postgres";
console.log("p" + createHash("sha256").update(P, "utf8").digest("hex").slice(0, 7));
```

### Java 17 or later

```java
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;

class ProjectRootHash {
    public static void main(String[] args) throws Exception {
        String path = "/workspace/docker-compose-postgres";
        byte[] digest = MessageDigest.getInstance("SHA-256")
                .digest(path.getBytes(StandardCharsets.UTF_8));
        System.out.println("p" + HexFormat.of().formatHex(digest).substring(0, 7));
    }
}
```
