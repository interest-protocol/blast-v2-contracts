#!/usr/bin/env node
// Builds the UNSIGNED transactions that give the launch stack's cancel roles to one new
// administrator, for the Blast multisig to review and sign. See README.md beside this file.
//
// This script never signs and never submits. It only: reads mainnet over GraphQL, asks the Sui
// CLI to serialize unsigned TransactionData (`sui client ptb --serialize-unsigned-transaction`),
// decodes those bytes again to check them against the plan, and, when asked, dry-runs or
// dev-inspects them (`sui client serialized-tx <bytes> --dry-run | --dev-inspect`).
//
//   node grant_cancel_admin.mjs roles
//   node grant_cancel_admin.mjs step1 [--recipient <address>] [--simulate] [--out <prefix>]
//   node grant_cancel_admin.mjs step2 --admin-cap <id> [--simulate] [--out <prefix>]
//   node grant_cancel_admin.mjs step2 --after-step1-bytes <file> [--out <prefix>]
//   node grant_cancel_admin.mjs step2 --shape-check <existing admin cap id> [--out <prefix>]
//   node grant_cancel_admin.mjs verify --admin-cap <id>
//
// Gas options for step1 and step2: --gas-coin <id> --gas-budget <MIST> --gas-price <MIST>.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import process from 'node:process';

// === Mainnet facts (deployments/sui/mainnet/2026-11-06-canonical-launch-stack.json, 2026-12-17-orders.json) ===

export const GRAPHQL = 'https://graphql.mainnet.sui.io/graphql';
export const MAINNET_CHAIN = '4btiuiMPvEENsttpZC7CZ53DruC3MAgfznDbASZ7DR6S';

export const MULTISIG = '0x818d6d7026632f82367a9ca2413a5bb28aeec2a1b8dedca919ef812577b4d0a2';
export const ADMIN_PACKAGE = '0xb4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd';
export const ACL = '0xec294e9b3ce0a0ffb123ab1a90dfedd2a368f20744e95c368726283c81e62f52';
export const SUPER_ADMIN_CAP = '0x7f0a3d293a9bb14cfbdc041b00f44ff118b7752710342c42d7f437d1072fc8fc';
const CORE_PACKAGE = '0xd70a8d11582fd1997380bc59bfd56a2f9028ebe11da74514ea3d386258d932fc';

/// The owner's cancel address and the AdminCap that the recorded step-1 bytes create for it.
export const RECIPIENT = '0xed7ba9119e330d5032637eb573a4078e6c80c2ae17e3c77382a90fc2fe640f92';
export const EXPECTED_ADMIN_CAP = '0xaf3373238449326598fcd0bd6a89491ca574f51bb58520aae072ce2c43c4387c';

/// Step 1 reproduces the recorded payload only with exactly this gas data.
const STEP1_GAS = {
    coin: '0xa6e84d87f65a7b048cea7f1bf92bad7d6e1457caa6394e472144d7e3647dd2d4',
    budget: '50000000',
    price: '1000',
};
/// Step 2 pays from another coin, so step 1's gas payment does not change the coin it names.
const STEP2_GAS = {
    coin: '0xf2ac80bd0dc94ab26c4503811030a43b886beee82a7cd39c2c5db5b7f1d462b3',
    budget: '100000000',
    price: '1000',
};

const packageCancel = (otw) => `${ADMIN_PACKAGE}::package_admin::CancelAdmin<${otw}>`;

/// Every cancel role of the launch stack, by the packages' original (defining) IDs. Each role
/// reaches only functions that drop a pending proposal; README.md lists them.
export const ROLES = [
    {
        key: 'domain',
        type: `${CORE_PACKAGE}::blast_domain::CancelAdmin`,
        cancels: 'pending configuration of core, vault, launchpad and presale',
    },
    {
        key: 'vault-upgrade',
        type: packageCancel('0xe99278bb86aa754d9a0496b2842d0fb9ac14a7ddec075d472baa069671efdecd::blast_vault_package::BLAST_VAULT_PACKAGE'),
        cancels: "the vault package's pending upgrade, immutability or notice change",
    },
    {
        key: 'launchpad-upgrade',
        type: packageCancel('0x9c2cef371c0e80648136f7ae65378ac9476e3fdb860538d00290e6e4f975b192::blast_fun::BLAST_FUN'),
        cancels: "the launchpad package's pending upgrade, immutability or notice change",
    },
    {
        key: 'presale-upgrade',
        type: packageCancel('0x1f44a8e9fab4380228fe9c1bcc27d99b7f6ea76a8e18b5c178ca18cd46fb33c4::blast_presale_package::BLAST_PRESALE_PACKAGE'),
        cancels: "the presale package's pending upgrade, immutability or notice change",
    },
    {
        key: 'migrators-upgrade',
        type: packageCancel('0xb8146388d5098524e767a8708354e5390d69ebb2840835d4426cd180df898df4::blast_migrators::BLAST_MIGRATORS'),
        cancels: "the migrators package's pending upgrade, immutability or notice change",
    },
    {
        key: 'orders-upgrade',
        type: packageCancel('0x3548cc77f3703e2a5ede355be462537b6ec636972bcc3faf2fd19b203444017d::blast_orders::BLAST_ORDERS'),
        cancels: "the orders package's pending upgrade, immutability or notice change",
    },
];

// === Pure plan construction ===

export function address(value, name = 'address') {
    if (typeof value !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(value)) {
        throw Error(`${name}: expected 0x followed by 64 hex characters`);
    }
    const lower = value.toLowerCase();
    if (/^0x0{64}$/.test(lower)) throw Error(`${name}: the zero address is not allowed`);
    return lower;
}

export function mist(value, name) {
    if (typeof value !== 'string' || !/^[1-9][0-9]*$/.test(value) || BigInt(value) > 18446744073709551615n) {
        throw Error(`${name}: expected a positive decimal number of MIST`);
    }
    return value;
}

/// The name the ACL stores and emits for a role: the type string without the leading `0x`s.
export function storedRoleName(type) {
    return type.replaceAll('0x', '');
}

export function buildStep1Plan(recipient) {
    return [{
        target: `${ADMIN_PACKAGE}::blast_acl::grant_admin`,
        typeArguments: [],
        inputs: [{ object: ACL }, { object: SUPER_ADMIN_CAP }, { pure: address(recipient, 'recipient') }],
    }];
}

export function buildStep2Plan(adminCap, roles = ROLES) {
    if (roles.length === 0) throw Error('no role left to grant');
    const cap = address(adminCap, 'admin cap');
    return roles.map((role) => ({
        target: `${ADMIN_PACKAGE}::blast_acl::grant_role`,
        typeArguments: [role.type],
        inputs: [{ object: ACL }, { object: SUPER_ADMIN_CAP }, { pure: cap }],
    }));
}

/// The read-only calls of `verify`: one `has_role` per role, then `admin_roles`.
export function buildVerifyPlan(adminCap) {
    const cap = address(adminCap, 'admin cap');
    const reader = (name, typeArguments) => ({
        target: `${ADMIN_PACKAGE}::blast_acl::${name}`,
        typeArguments,
        inputs: [{ object: ACL }, { pure: cap }],
    });
    return [...ROLES.map((role) => reader('has_role', [role.type])), reader('admin_roles', [])];
}

/// `sui client ptb` arguments. The last flag makes the CLI print bytes instead of sending.
export function renderPtbArgs(plan, gas) {
    const args = ['client', '--client.env', 'mainnet', 'ptb'];
    for (const call of plan) {
        args.push('--move-call', call.target);
        if (call.typeArguments.length > 0) args.push(`<${call.typeArguments.join(',')}>`);
        for (const input of call.inputs) args.push(`@${input.object ?? input.pure}`);
    }
    args.push('--gas-budget', mist(gas.budget, 'gas budget'));
    if (gas.coin) args.push('--gas-coin', `@${address(gas.coin, 'gas coin')}`);
    if (gas.price) args.push('--gas-price', mist(gas.price, 'gas price'));
    return [...args, '--sender', `@${MULTISIG}`, '--serialize-unsigned-transaction'];
}

const BASE58 = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

export function base58Decode(text) {
    let value = 0n;
    for (const character of text) {
        const digit = BASE58.indexOf(character);
        if (digit < 0) throw Error('invalid base58 text');
        value = value * 58n + BigInt(digit);
    }
    const hex = value.toString(16);
    const body = Buffer.from(hex.length % 2 ? `0${hex}` : hex, 'hex');
    const zeros = text.length - text.replace(/^1+/, '').length;
    return Buffer.concat([Buffer.alloc(zeros), value === 0n ? Buffer.alloc(0) : body]);
}

/// Rewrites the version and digest of the one owned-object reference to `id` inside
/// base64 TransactionData. Used only to name the SuperAdminCap as step 1 will leave it.
export function patchOwnedRef(transactionData, id, from, to) {
    const encode = (ref) => {
        const version = Buffer.alloc(8);
        version.writeBigUInt64LE(BigInt(ref.version));
        const digest = base58Decode(ref.digest);
        if (digest.length !== 32) throw Error('object digest must be 32 bytes');
        return Buffer.concat([Buffer.from(address(id, 'object id').slice(2), 'hex'), version, Buffer.from([32]), digest]);
    };
    const bytes = Buffer.from(transactionData, 'base64');
    const before = encode(from);
    const at = bytes.indexOf(before);
    if (at < 0 || bytes.indexOf(before, at + 1) >= 0) {
        throw Error('expected exactly one reference to the object at its current version');
    }
    encode(to).copy(bytes, at);
    return bytes.toString('base64');
}

function renderType(tag) {
    if (typeof tag === 'string') return tag;
    const { address: owner, module, name, type_args: inner } = tag.struct;
    const suffix = inner.length > 0 ? `<${inner.map(renderType).join(',')}>` : '';
    return `0x${owner}::${module}::${name}${suffix}`;
}

/// Reads decoded TransactionData (`sui keytool decode-or-verify-tx --json`) back into the shape
/// of a plan plus its gas data, so the bytes themselves are what gets reviewed.
export function describeDecoded(decoded) {
    const data = decoded.tx.V1;
    const programmable = data.kind.ProgrammableTransaction;
    const inputs = programmable.inputs.map((input) => {
        if (input.Pure) return { pure: `0x${Buffer.from(input.Pure).toString('hex')}` };
        if (input.Object.SharedObject) {
            const shared = input.Object.SharedObject;
            return { object: shared.id, shared: true, mutable: shared.mutability === 'Mutable' };
        }
        const [id, version, digest] = input.Object.ImmOrOwnedObject;
        return { object: id, version: String(version), digest };
    });
    const calls = programmable.commands.map((command) => {
        const call = command.MoveCall;
        if (!call) throw Error('unexpected command: only Move calls are allowed');
        return {
            target: `${call.package}::${call.module}::${call.function}`,
            typeArguments: call.type_arguments.map(renderType),
            inputs: call.arguments.map((argument) => {
                if (argument.Input === undefined) throw Error('unexpected argument: only plain inputs are allowed');
                return inputs[argument.Input];
            }),
        };
    });
    const payment = data.gas_data.payment.map(([id, version, digest]) => ({ object: id, version: String(version), digest }));
    return {
        sender: data.sender,
        calls,
        gas: { payment, owner: data.gas_data.owner, price: String(data.gas_data.price), budget: String(data.gas_data.budget) },
        expiration: data.expiration,
    };
}

/// Throws unless the decoded bytes are exactly the plan, sent and paid by the multisig.
export function assertMatchesPlan(described, plan, gas) {
    const fail = (message) => { throw Error(`built bytes do not match the plan: ${message}`); };
    if (described.sender !== MULTISIG || described.gas.owner !== MULTISIG) fail('sender or gas owner');
    if (described.expiration !== 'None') fail('expiration');
    if (described.gas.budget !== gas.budget) fail('gas budget');
    if (gas.price && described.gas.price !== gas.price) fail('gas price');
    if (described.gas.payment.length !== 1) fail('expected one gas coin');
    if (gas.coin && described.gas.payment[0].object !== gas.coin) fail('gas coin');
    if (described.calls.length !== plan.length) fail('number of calls');
    plan.forEach((call, index) => {
        const built = described.calls[index];
        if (built.target !== call.target) fail(`call ${index + 1} target`);
        if (JSON.stringify(built.typeArguments) !== JSON.stringify(call.typeArguments)) fail(`call ${index + 1} type arguments`);
        if (built.inputs.length !== call.inputs.length) fail(`call ${index + 1} argument count`);
        call.inputs.forEach((input, position) => {
            const actual = built.inputs[position];
            if ((actual.object ?? actual.pure) !== (input.object ?? input.pure)) fail(`call ${index + 1} argument ${position}`);
            if ((input.pure === undefined) !== (actual.pure === undefined)) fail(`call ${index + 1} argument ${position} kind`);
        });
    });
}

// === Chain reads and the Sui CLI ===

const SUI = process.env.SUI_BIN ?? 'sui';

function sui(args) {
    return execFileSync(SUI, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024 });
}

async function graphql(query, variables = {}) {
    const response = await fetch(process.env.SUI_GRAPHQL_URL ?? GRAPHQL, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ query, variables }),
    });
    const body = await response.json();
    if (body.errors) throw Error(`GraphQL: ${JSON.stringify(body.errors)}`);
    return body.data;
}

const OBJECT = `query($id: SuiAddress!) { chainIdentifier epoch { referenceGasPrice } object(address: $id) {
    version digest
    owner { __typename ... on AddressOwner { address { address } } }
    asMoveObject { contents { type { repr } json } } } }`;

async function readObject(id) {
    const data = await graphql(OBJECT, { id });
    if (data.chainIdentifier !== MAINNET_CHAIN) throw Error('the GraphQL endpoint is not Sui mainnet');
    if (!data.object) throw Error(`object ${id} does not exist on mainnet`);
    return {
        version: String(data.object.version),
        digest: data.object.digest,
        owner: data.object.owner.address?.address ?? data.object.owner.__typename,
        type: data.object.asMoveObject?.contents.type.repr,
        json: data.object.asMoveObject?.contents.json,
        referenceGasPrice: BigInt(data.epoch.referenceGasPrice),
    };
}

/// The roles `adminCap` holds in the ACL, as stored names, or null when it is not a live admin.
async function readRoles(adminsTable, adminCap) {
    const name = { type: '0x2::object::ID', bcs: Buffer.from(adminCap.slice(2), 'hex').toString('base64') };
    const data = await graphql(
        `query($table: SuiAddress!, $name: DynamicFieldName!) { address(address: $table) {
            dynamicField(name: $name) { value { ... on MoveValue { json } } } } }`,
        { table: adminsTable, name },
    );
    const field = data.address?.dynamicField;
    return field ? field.value.json.contents : null;
}

/// Checks that the root, the ACL and the gas coin are what the transaction assumes.
async function preflight(gas) {
    const [acl, root, coin] = await Promise.all([readObject(ACL), readObject(SUPER_ADMIN_CAP), readObject(gas.coin)]);
    if (acl.type !== `${ADMIN_PACKAGE}::blast_acl::ACL`) throw Error('the ACL has an unexpected type');
    if (acl.json.super_admin_cap_id !== SUPER_ADMIN_CAP) throw Error('the ACL no longer names this SuperAdminCap as its root');
    if (root.owner !== MULTISIG) throw Error(`the SuperAdminCap is owned by ${root.owner}, not the multisig`);
    if (coin.owner !== MULTISIG) throw Error(`gas coin ${gas.coin} is owned by ${coin.owner}, not the multisig`);
    if (coin.type !== '0x0000000000000000000000000000000000000000000000000000000000000002::coin::Coin<0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI>') {
        throw Error(`gas coin ${gas.coin} is not a SUI coin`);
    }
    if (BigInt(coin.json.balance) < BigInt(gas.budget)) throw Error('the gas coin holds less than the gas budget');
    if (BigInt(gas.price) < acl.referenceGasPrice) throw Error(`gas price ${gas.price} is below the reference price ${acl.referenceGasPrice}`);
    return { acl, root, coin };
}

function decode(transactionData) {
    return describeDecoded(JSON.parse(sui(['keytool', 'decode-or-verify-tx', '--tx-bytes', transactionData, '--json'])));
}

function digestOf(transactionData) {
    return sui(['client', '--client.env', 'mainnet', 'serialized-tx', transactionData, '--tx-digest']).trim().split('\n').pop().trim();
}

/// Builds unsigned bytes for `plan` and proves, by decoding them, that they hold exactly the plan.
function buildUnsigned(plan, gas) {
    const transactionData = sui(renderPtbArgs(plan, gas)).trim();
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(transactionData)) throw Error('the Sui CLI did not print base64 transaction bytes');
    assertMatchesPlan(decode(transactionData), plan, gas);
    return transactionData;
}

/// Dry-runs bytes with their own sender. Nothing is signed or sent.
function dryRun(transactionData) {
    const raw = JSON.parse(sui(['client', '--client.env', 'mainnet', 'serialized-tx', transactionData, '--dry-run', '--json']));
    return { effects: raw.effects, events: raw.events, objectChanges: raw.objectChanges, balanceChanges: raw.balanceChanges };
}

// === Reports ===

function printTransaction(title, transactionData) {
    const described = decode(transactionData);
    console.log(`\n${title}`);
    console.log(`  digest      ${digestOf(transactionData)}`);
    console.log(`  sender      ${described.sender}`);
    described.calls.forEach((call, index) => {
        console.log(`  call ${index + 1}      ${call.target}`);
        for (const type of call.typeArguments) console.log(`    type      ${type}`);
        for (const input of call.inputs) {
            const detail = input.pure !== undefined ? `pure ${input.pure}`
                : input.shared ? `shared object ${input.object}${input.mutable ? ' (mutable)' : ''}`
                : `owned object ${input.object} at version ${input.version}`;
            console.log(`    argument  ${detail}`);
        }
    });
    const coin = described.gas.payment[0];
    console.log(`  gas coin    ${coin.object} at version ${coin.version}`);
    console.log(`  gas budget  ${described.gas.budget} MIST (the most it can spend)`);
    console.log(`  gas price   ${described.gas.price} MIST`);
    console.log(`  expiration  ${described.expiration}`);
    console.log(`\nUnsigned transaction bytes (base64):\n${transactionData}`);
}

function printDryRun(result) {
    const gas = result.effects.gasUsed;
    const net = BigInt(gas.computationCost) + BigInt(gas.storageCost) - BigInt(gas.storageRebate);
    console.log(`\nDry run on mainnet: ${result.effects.status.status}${result.effects.status.error ? ` (${result.effects.status.error})` : ''}`);
    for (const change of result.objectChanges) {
        const owner = change.owner?.AddressOwner ?? (change.owner?.Shared ? 'shared' : change.owner?.ObjectOwner ? `object ${change.owner.ObjectOwner}` : 'n/a');
        console.log(`  ${change.type.padEnd(8)} ${change.objectType}\n           ${change.objectId} owner ${owner}`);
    }
    for (const event of result.events) console.log(`  event    ${event.type}\n           ${JSON.stringify(event.parsedJson)}`);
    for (const change of result.balanceChanges) console.log(`  balance  ${change.owner.AddressOwner} ${change.amount} MIST of ${change.coinType}`);
    console.log(`  gas      ${net} MIST net (computation ${gas.computationCost}, storage ${gas.storageCost}, rebate ${gas.storageRebate})`);
}

function assertSuccess(result, what) {
    if (result.effects.status.status !== 'success') throw Error(`${what}: the dry run failed: ${result.effects.status.error}`);
}

function grantedRoles(result, adminCap) {
    return result.events
        .filter((event) => event.type === `${ADMIN_PACKAGE}::blast_admin_events::AdminRoleGranted` && event.parsedJson.admin_cap_id === adminCap)
        .map((event) => event.parsedJson.role);
}

function save(prefix, transactionData, result) {
    if (!prefix) return;
    if (transactionData) writeFileSync(`${prefix}.unsigned.b64`, `${transactionData}\n`);
    if (result) writeFileSync(`${prefix}.dry-run.json`, `${JSON.stringify(result, null, 2)}\n`);
}

// === Commands ===

function parseOptions(argv, allowed) {
    const options = {};
    for (let index = 0; index < argv.length; index += 1) {
        const name = argv[index];
        if (!allowed.includes(name)) throw Error(`unknown option ${name}`);
        if (name === '--simulate') options.simulate = true;
        else {
            if (argv[index + 1] === undefined) throw Error(`${name} needs a value`);
            options[name.slice(2)] = argv[index += 1];
        }
    }
    return options;
}

function gasFrom(options, defaults) {
    return {
        coin: address(options['gas-coin'] ?? defaults.coin, 'gas coin'),
        budget: mist(options['gas-budget'] ?? defaults.budget, 'gas budget'),
        price: mist(options['gas-price'] ?? defaults.price, 'gas price'),
    };
}

const GAS_OPTIONS = ['--gas-coin', '--gas-budget', '--gas-price'];

async function step1(argv) {
    const options = parseOptions(argv, ['--recipient', '--simulate', '--out', ...GAS_OPTIONS]);
    const recipient = address(options.recipient ?? RECIPIENT, 'recipient');
    if (recipient === MULTISIG) throw Error('the recipient is the multisig itself: that adds no independent veto');
    const gas = gasFrom(options, STEP1_GAS);
    await preflight(gas);
    const transactionData = buildUnsigned(buildStep1Plan(recipient), gas);
    printTransaction('Step 1: create an administrator that holds no role yet', transactionData);
    let result;
    if (options.simulate) {
        result = dryRun(transactionData);
        printDryRun(result);
        assertSuccess(result, 'step 1');
    }
    save(options.out, transactionData, result);
}

/// The AdminCap and the SuperAdminCap reference that these exact step-1 bytes produce.
function outcomeOfStep1(step1Bytes) {
    const described = decode(step1Bytes);
    assertMatchesPlan(described, buildStep1Plan(described.calls[0]?.inputs[2]?.pure), {
        budget: described.gas.budget,
    });
    const result = dryRun(step1Bytes);
    assertSuccess(result, 'step 1');
    const granted = result.events.filter((event) => event.type === `${ADMIN_PACKAGE}::blast_admin_events::AdminGranted`);
    if (granted.length !== 1) throw Error('step 1 must emit exactly one AdminGranted event');
    const root = result.effects.mutated.find((entry) => entry.reference.objectId === SUPER_ADMIN_CAP);
    if (!root) throw Error('step 1 does not use the SuperAdminCap');
    return {
        adminCap: granted[0].parsedJson.admin_cap_id,
        recipient: granted[0].parsedJson.recipient,
        root: { version: String(root.reference.version), digest: root.reference.digest },
        gasCoin: result.effects.gasObject.reference.objectId,
        digest: result.effects.transactionDigest,
    };
}

async function step2(argv) {
    const options = parseOptions(argv, ['--admin-cap', '--after-step1-bytes', '--shape-check', '--simulate', '--out', ...GAS_OPTIONS]);
    const gas = gasFrom(options, STEP2_GAS);
    const { acl, root } = await preflight(gas);
    const adminsTable = acl.json.admins.id;

    if (options['shape-check']) {
        // The same calls against a live administrator, dry-run only. The bytes are never shown
        // or saved: signing them would grant these roles to that other administrator.
        const standIn = address(options['shape-check'], 'stand-in admin cap');
        const held = await readRoles(adminsTable, standIn);
        if (held === null) throw Error('the stand-in must be a live administrator');
        if (ROLES.some((role) => held.includes(storedRoleName(role.type)))) throw Error('the stand-in already holds one of the roles');
        const result = dryRun(buildUnsigned(buildStep2Plan(standIn), gas));
        printDryRun(result);
        assertSuccess(result, 'shape check');
        const expected = ROLES.map((role) => storedRoleName(role.type));
        if (JSON.stringify(grantedRoles(result, standIn)) !== JSON.stringify(expected)) throw Error('the granted role names differ from the role list');
        console.log(`\nShape check passed: all ${ROLES.length} grant_role calls resolve and record the expected role names.`);
        console.log('This proves the call shape only. It was run against a stand-in administrator, not the cancel administrator.');
        save(options.out, null, result);
        return;
    }

    if (options['after-step1-bytes']) {
        // Step 1 has not executed. Build step 2 against the SuperAdminCap as step 1 will leave it.
        if (options.simulate) throw Error('step 2 cannot be simulated before step 1 executes');
        const outcome = outcomeOfStep1(readFileSync(options['after-step1-bytes'], 'utf8').trim());
        if (options['admin-cap'] && address(options['admin-cap'], 'admin cap') !== outcome.adminCap) {
            throw Error(`--admin-cap differs from the cap step 1 creates (${outcome.adminCap})`);
        }
        if (outcome.gasCoin === gas.coin) throw Error('step 2 must pay from a different gas coin than step 1');
        if (await readRoles(adminsTable, outcome.adminCap) !== null) throw Error('that administrator already exists: build step 2 with --admin-cap instead');
        const plan = buildStep2Plan(outcome.adminCap);
        const live = buildUnsigned(plan, gas);
        const transactionData = patchOwnedRef(live, SUPER_ADMIN_CAP, root, outcome.root);
        const described = decode(transactionData);
        assertMatchesPlan(described, plan, gas);
        const named = described.calls[0].inputs[1];
        if (named.version !== outcome.root.version || named.digest !== outcome.root.digest) throw Error('the SuperAdminCap reference was not rewritten');
        printTransaction(`Step 2: grant ${plan.length} cancel roles to ${outcome.adminCap}`, transactionData);
        console.log(`\nBuilt BEFORE step 1 executed. Valid only if step 1 executes with digest ${outcome.digest}:`);
        console.log(`it names the SuperAdminCap at version ${outcome.root.version}, which exists only after that transaction.`);
        console.log('It cannot be simulated until then. After step 1, rebuild with --admin-cap --simulate and compare the digest.');
        save(options.out, transactionData, null);
        return;
    }

    if (!options['admin-cap']) throw Error('step2 needs --admin-cap, --after-step1-bytes or --shape-check');
    const adminCap = address(options['admin-cap'], 'admin cap');
    const held = await readRoles(adminsTable, adminCap);
    if (held === null) {
        throw Error(`${adminCap} is not a live administrator yet. Execute step 1 first, or use --after-step1-bytes.`);
    }
    const cap = await readObject(adminCap);
    console.log(`AdminCap ${adminCap} is live, owned by ${cap.owner}, and holds ${held.length} role(s).`);
    const missing = ROLES.filter((role) => !held.includes(storedRoleName(role.type)));
    for (const role of ROLES) if (!missing.includes(role)) console.log(`  already granted, skipped: ${role.type}`);
    const plan = buildStep2Plan(adminCap, missing);
    const transactionData = buildUnsigned(plan, gas);
    printTransaction(`Step 2: grant ${plan.length} cancel roles to ${adminCap}`, transactionData);
    let result;
    if (options.simulate) {
        result = dryRun(transactionData);
        printDryRun(result);
        assertSuccess(result, 'step 2');
        const expected = missing.map((role) => storedRoleName(role.type));
        if (JSON.stringify(grantedRoles(result, adminCap)) !== JSON.stringify(expected)) throw Error('the granted role names differ from the role list');
    }
    save(options.out, transactionData, result);
}

async function verify(argv) {
    const options = parseOptions(argv, ['--admin-cap']);
    const adminCap = address(options['admin-cap'] ?? EXPECTED_ADMIN_CAP, 'admin cap');
    const acl = await readObject(ACL);
    if (await readRoles(acl.json.admins.id, adminCap) === null) {
        console.log(`${adminCap} is NOT a live administrator (not granted yet, or revoked).`);
        process.exitCode = 1;
        return;
    }
    const cap = await readObject(adminCap);
    // Read-only: the ACL's own `has_role` and `admin_roles`, through dev-inspect.
    const transactionData = sui(renderPtbArgs(buildVerifyPlan(adminCap), { budget: '50000000' })).trim();
    const inspected = JSON.parse(sui(['client', '--client.env', 'mainnet', 'serialized-tx', transactionData, '--dev-inspect', '--json']));
    const values = inspected.command_outputs.map((output) => output.returnValues[0].json);
    const held = values.pop();
    console.log(`AdminCap ${adminCap}\n  owner ${cap.owner}`);
    ROLES.forEach((role, index) => console.log(`  has_role ${values[index] ? 'yes' : 'NO '} ${role.type}`));
    const expected = ROLES.map((role) => storedRoleName(role.type));
    const extra = held.filter((name) => !expected.includes(name));
    console.log(`  admin_roles returns ${held.length} role(s)${extra.length ? `, including ${extra.length} that are not cancel roles:` : ', all of them cancel roles.'}`);
    for (const name of extra) console.log(`    ${name}`);
    if (values.some((value) => value !== true) || extra.length > 0) process.exitCode = 1;
}

function roles() {
    for (const role of ROLES) console.log(`${role.type}\n    cancels ${role.cancels}`);
}

async function main(argv) {
    const [command, ...rest] = argv;
    if (command === 'roles') roles();
    else if (command === 'step1') await step1(rest);
    else if (command === 'step2') await step2(rest);
    else if (command === 'verify') await verify(rest);
    else throw Error('usage: grant_cancel_admin.mjs roles | step1 | step2 | verify (see the header of this file)');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    main(process.argv.slice(2)).catch((error) => {
        console.error(`error: ${error.message}`);
        process.exitCode = 1;
    });
}
