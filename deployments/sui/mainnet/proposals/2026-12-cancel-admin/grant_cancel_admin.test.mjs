// Offline checks of the plan construction: `node --test grant_cancel_admin.test.mjs`.
// They read the recorded payloads beside this file and never open the network or the Sui CLI.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
    ACL, ADMIN_PACKAGE, EXPECTED_ADMIN_CAP, MULTISIG, RECIPIENT, ROLES, SUPER_ADMIN_CAP,
    address, assertMatchesPlan, base58Decode, buildStep1Plan, buildStep2Plan, buildVerifyPlan,
    describeDecoded, patchOwnedRef, renderPtbArgs, storedRoleName,
} from './grant_cancel_admin.mjs';

const recorded = (name) => readFileSync(new URL(name, import.meta.url), 'utf8').trim();
const hex = (value) => Buffer.from(value.slice(2), 'hex');

test('the role list is six distinct cancel roles and nothing else', () => {
    assert.equal(ROLES.length, 6);
    assert.equal(new Set(ROLES.map((role) => role.type)).size, 6);
    for (const role of ROLES) assert.match(role.type, /::(blast_domain|package_admin)::CancelAdmin(<0x[0-9a-f]{64}::[a-z_]+::[A-Z_]+>)?$/);
    assert.equal(
        storedRoleName(ROLES[1].type),
        'b4c52669d7a07ce26d8fc91ba577b0a05f1f3d0cb9b1ba230c6419fb7ddd55fd::package_admin::CancelAdmin<e99278bb86aa754d9a0496b2842d0fb9ac14a7ddec075d472baa069671efdecd::blast_vault_package::BLAST_VAULT_PACKAGE>',
    );
});

test('step 1 is one grant_admin call and never signs or sends', () => {
    const args = renderPtbArgs(buildStep1Plan(RECIPIENT), { budget: '50000000', price: '1000' });
    assert.deepEqual(args.slice(4, 9), ['--move-call', `${ADMIN_PACKAGE}::blast_acl::grant_admin`, `@${ACL}`, `@${SUPER_ADMIN_CAP}`, `@${RECIPIENT}`]);
    assert.deepEqual(args.slice(-3), ['--sender', `@${MULTISIG}`, '--serialize-unsigned-transaction']);
    assert.equal(args.filter((arg) => arg === '--move-call').length, 1);
});

test('step 2 is one grant_role call per role, all for the same administrator', () => {
    const plan = buildStep2Plan(EXPECTED_ADMIN_CAP);
    assert.deepEqual(plan.map((call) => call.typeArguments[0]), ROLES.map((role) => role.type));
    for (const call of plan) {
        assert.equal(call.target, `${ADMIN_PACKAGE}::blast_acl::grant_role`);
        assert.deepEqual(call.inputs, [{ object: ACL }, { object: SUPER_ADMIN_CAP }, { pure: EXPECTED_ADMIN_CAP }]);
    }
    assert.throws(() => buildStep2Plan(EXPECTED_ADMIN_CAP, []), /no role left/);
    assert.equal(buildVerifyPlan(EXPECTED_ADMIN_CAP).length, ROLES.length + 1);
});

test('malformed and zero addresses are refused', () => {
    assert.throws(() => address('0x1'), /64 hex/);
    assert.throws(() => address(`0x${'0'.repeat(64)}`), /zero address/);
    assert.throws(() => buildStep1Plan('ed7ba9119e330d5032637eb573a4078e6c80c2ae17e3c77382a90fc2fe640f92'), /64 hex/);
});

test('the recorded step-1 bytes name the multisig, the root, the ACL and the recipient', () => {
    const bytes = Buffer.from(recorded('step-1-grant-admin.unsigned.b64'), 'base64');
    for (const value of [MULTISIG, ACL, SUPER_ADMIN_CAP, RECIPIENT, ADMIN_PACKAGE]) assert.ok(bytes.includes(hex(value)));
    assert.ok(bytes.includes(Buffer.from('grant_admin')));
    assert.ok(!bytes.includes(Buffer.from('grant_role')));
});

test('the recorded step-2 bytes name the expected administrator and every role', () => {
    const bytes = Buffer.from(recorded('step-2-grant-roles.unsigned.b64'), 'base64');
    for (const value of [MULTISIG, ACL, SUPER_ADMIN_CAP, EXPECTED_ADMIN_CAP]) assert.ok(bytes.includes(hex(value)));
    for (const name of ['BLAST_VAULT_PACKAGE', 'BLAST_FUN', 'BLAST_PRESALE_PACKAGE', 'BLAST_MIGRATORS', 'BLAST_ORDERS', 'blast_domain']) {
        assert.ok(bytes.includes(Buffer.from(name)));
    }
    assert.ok(!bytes.includes(Buffer.from('grant_admin')));
    const dryRun = JSON.parse(recorded('step-1-grant-admin.dry-run.json'));
    assert.equal(dryRun.events[0].parsedJson.admin_cap_id, EXPECTED_ADMIN_CAP);
    const root = dryRun.effects.mutated.find((entry) => entry.reference.objectId === SUPER_ADMIN_CAP).reference;
    const version = Buffer.alloc(8);
    version.writeBigUInt64LE(BigInt(root.version));
    assert.ok(bytes.includes(Buffer.concat([hex(SUPER_ADMIN_CAP), version, Buffer.from([32]), base58Decode(root.digest)])));
});

test('patching rewrites exactly one owned reference', () => {
    const digestA = '4ceuqDZBc8eDwXywrPgBTxivujrXBqW26eTKBXxjzBee';
    const digestB = 'C9cMe9fTFrZ5NCTnNHpxcSpGh8HDLaF1EdM7GaXPLVAQ';
    const version = Buffer.alloc(8);
    version.writeBigUInt64LE(7n);
    const reference = Buffer.concat([hex(SUPER_ADMIN_CAP), version, Buffer.from([32]), base58Decode(digestA)]);
    const data = Buffer.concat([Buffer.from([1, 2, 3]), reference, Buffer.from([4, 5])]).toString('base64');
    const patched = Buffer.from(patchOwnedRef(data, SUPER_ADMIN_CAP, { version: '7', digest: digestA }, { version: '9', digest: digestB }), 'base64');
    assert.equal(patched.length, reference.length + 5);
    assert.equal(patched.readBigUInt64LE(3 + 32), 9n);
    assert.ok(patched.includes(base58Decode(digestB)));
    assert.deepEqual([...patched.subarray(0, 3), ...patched.subarray(-2)], [1, 2, 3, 4, 5]);
    assert.throws(() => patchOwnedRef(data, SUPER_ADMIN_CAP, { version: '8', digest: digestA }, { version: '9', digest: digestB }), /exactly one/);
});

test('decoded bytes that differ from the plan are refused', () => {
    const input = (value) => ({ Pure: [...hex(value)] });
    const decoded = (recipient, sender = MULTISIG) => ({ tx: { V1: {
        kind: { ProgrammableTransaction: {
            inputs: [
                { Object: { SharedObject: { id: ACL, initial_shared_version: 1, mutability: 'Mutable' } } },
                { Object: { ImmOrOwnedObject: [SUPER_ADMIN_CAP, 5, 'x'] } },
                input(recipient),
            ],
            commands: [{ MoveCall: {
                package: ADMIN_PACKAGE, module: 'blast_acl', function: 'grant_admin', type_arguments: [],
                arguments: [{ Input: 0 }, { Input: 1 }, { Input: 2 }],
            } }],
        } },
        sender,
        gas_data: { payment: [[ACL, 1, 'y']], owner: sender, price: 1000, budget: 50000000 },
        expiration: 'None',
    } } });
    const plan = buildStep1Plan(RECIPIENT);
    const gas = { budget: '50000000', price: '1000' };
    assertMatchesPlan(describeDecoded(decoded(RECIPIENT)), plan, gas);
    assert.throws(() => assertMatchesPlan(describeDecoded(decoded(MULTISIG)), plan, gas), /argument 2/);
    assert.throws(() => assertMatchesPlan(describeDecoded(decoded(RECIPIENT, RECIPIENT)), plan, gas), /sender/);
    assert.throws(() => assertMatchesPlan(describeDecoded(decoded(RECIPIENT)), plan, { budget: '1', price: '1000' }), /gas budget/);
});
