import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';

export const CONVERSATION_SCHEMA = `
CREATE TABLE IF NOT EXISTS masari_ai_conversations (
 account_id uuid NOT NULL REFERENCES ai_accounts(account_id),
 conversation_id uuid NOT NULL,
 revision bigint NOT NULL DEFAULT 1 CHECK (revision >= 1),
 created_at timestamptz NOT NULL,
 updated_at timestamptz NOT NULL,
 title_updated_at timestamptz NOT NULL,
 deleted_at timestamptz,
 title_key_version smallint,
 title_nonce bytea,
 title_ciphertext bytea,
 title_tag bytea,
 PRIMARY KEY (account_id, conversation_id),
 CHECK ((deleted_at IS NULL AND title_key_version=1 AND title_nonce IS NOT NULL AND title_ciphertext IS NOT NULL AND title_tag IS NOT NULL)
 OR (deleted_at IS NOT NULL AND title_key_version IS NULL AND title_nonce IS NULL AND title_ciphertext IS NULL AND title_tag IS NULL))
);
CREATE INDEX IF NOT EXISTS masari_ai_conversations_order_idx ON masari_ai_conversations(account_id, conversation_id);
CREATE TABLE IF NOT EXISTS masari_ai_conversation_messages (
 account_id uuid NOT NULL,
 conversation_id uuid NOT NULL,
 message_id uuid NOT NULL,
 created_at timestamptz NOT NULL,
 key_version smallint NOT NULL CHECK (key_version=1),
 nonce bytea NOT NULL,
 ciphertext bytea NOT NULL,
 auth_tag bytea NOT NULL,
 PRIMARY KEY (account_id, conversation_id, message_id),
 FOREIGN KEY (account_id, conversation_id) REFERENCES masari_ai_conversations(account_id, conversation_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS masari_ai_conversation_messages_order_idx ON masari_ai_conversation_messages(account_id, conversation_id, created_at, message_id);
`;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PAGE=100;
const aad=(...p)=>Buffer.from(['masari-assistant','v1',...p].join(':'));
function seal(v,k,a){const n=randomBytes(12),c=createCipheriv('aes-256-gcm',k,n);c.setAAD(a);const ciphertext=Buffer.concat([c.update(Buffer.from(JSON.stringify(v))),c.final()]);return {version:1,nonce:n,ciphertext,tag:c.getAuthTag()};}
function open(e,k,a){if(Number(e.key_version??e.version)!==1)throw new Error('Unsupported key version');const d=createDecipheriv('aes-256-gcm',k,e.nonce);d.setAAD(a);d.setAuthTag(e.tag??e.auth_tag);return JSON.parse(Buffer.concat([d.update(e.ciphertext),d.final()]).toString('utf8'));}
export class ConversationNotFoundError extends Error{constructor(){super('Conversation not found');this.code='conversation_not_found';}}
export class ConversationDeletedError extends Error{constructor(){super('Conversation deleted');this.code='conversation_deleted';}}
export function createOracleConversationStore({pool,encryptionKey,now=()=>new Date()}={}) {
 if(!pool||typeof pool.query!=='function'||typeof pool.connect!=='function')throw new TypeError('PostgreSQL pool required');
 const key=Buffer.from(encryptionKey??[]);if(key.length!==32)throw new TypeError('32-byte conversation key required');
 const account=id=>{if(typeof id!=='string'||!UUID.test(id))throw new TypeError('Invalid account');};
 const conv=id=>{if(typeof id!=='string'||!UUID.test(id))throw new TypeError('Invalid conversation');};
 const ta=(a,c)=>aad(a,c,'title'),ma=(a,c,m)=>aad(a,c,m);
 const title=(a,c,t)=>seal(t,key,ta(a,c));
 const summary=(a,r)=>{const deletedAt=r.deleted_at==null?null:new Date(r.deleted_at).toISOString();return {id:r.conversation_id,revision:Number(r.revision),createdAt:new Date(r.created_at).toISOString(),updatedAt:new Date(r.updated_at).toISOString(),titleUpdatedAt:new Date(r.title_updated_at).toISOString(),deletedAt,title:deletedAt?null:open({key_version:r.title_key_version,nonce:r.title_nonce,ciphertext:r.title_ciphertext,tag:r.title_tag},key,ta(a,r.conversation_id))};};
 async function tx(fn){const c=await pool.connect();try{await c.query('BEGIN');const x=await fn(c);await c.query('COMMIT');return x;}catch(e){try{await c.query('ROLLBACK');}catch{}throw e;}finally{c.release();}}
 async function listConversations(a,{after=null,limit=PAGE}={}){account(a);if(after!==null&&!UUID.test(after))throw new TypeError('Invalid cursor');if(!Number.isInteger(limit)||limit<1||limit>PAGE)throw new TypeError('Invalid limit');const r=await pool.query('SELECT conversation_id,revision,created_at,updated_at,title_updated_at,deleted_at,title_key_version,title_nonce,title_ciphertext,title_tag FROM masari_ai_conversations WHERE account_id=$1 AND ($2::uuid IS NULL OR conversation_id>$2::uuid) ORDER BY conversation_id LIMIT $3',[a,after,limit]);return {items:r.rows.map(x=>summary(a,x)),nextCursor:r.rows.length===limit?r.rows.at(-1).conversation_id:null};}
 async function createConversation(a,{id,title:label,createdAt}){account(a);conv(id);const date=new Date(createdAt);if(Number.isNaN(+date))throw new TypeError('Invalid date');const e=title(a,id,label);const r=await pool.query('INSERT INTO masari_ai_conversations(account_id,conversation_id,revision,created_at,updated_at,title_updated_at,title_key_version,title_nonce,title_ciphertext,title_tag) VALUES($1,$2,1,$3,$3,$3,$4,$5,$6,$7) ON CONFLICT(account_id,conversation_id) DO NOTHING RETURNING conversation_id,revision,created_at,updated_at,title_updated_at,deleted_at,title_key_version,title_nonce,title_ciphertext,title_tag',[a,id,date,e.version,e.nonce,e.ciphertext,e.tag]);if(!r.rowCount){const x=new Error('Conflict');x.code='conversation_conflict';throw x;}return summary(a,r.rows[0]);}
 async function getConversation(a,id,{cursor=null,limit=PAGE}={}){account(a);conv(id);if(!Number.isInteger(limit)||limit<1||limit>PAGE)throw new TypeError('Invalid limit');const f=await pool.query('SELECT conversation_id,revision,created_at,updated_at,title_updated_at,deleted_at,title_key_version,title_nonce,title_ciphertext,title_tag FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2',[a,id]);if(!f.rowCount)return null;const meta=summary(a,f.rows[0]);if(meta.deletedAt)return {...meta,messages:[],nextCursor:null};let cur=null;if(cursor){try{cur=JSON.parse(Buffer.from(cursor,'base64url').toString());}catch{throw new TypeError('Invalid cursor');}if(!Array.isArray(cur)||cur.length!==2||Number.isNaN(Date.parse(cur[0]))||!UUID.test(cur[1]))throw new TypeError('Invalid cursor');}const r=await pool.query('SELECT message_id,created_at,key_version,nonce,ciphertext,auth_tag FROM masari_ai_conversation_messages WHERE account_id=$1 AND conversation_id=$2 AND ($3::timestamptz IS NULL OR (created_at,message_id)>($3::timestamptz,$4::uuid)) ORDER BY created_at,message_id LIMIT $5',[a,id,cur?.[0]??null,cur?.[1]??null,limit]);const messages=r.rows.map(x=>({id:x.message_id,...open({key_version:x.key_version,nonce:x.nonce,ciphertext:x.ciphertext,auth_tag:x.auth_tag},key,ma(a,id,x.message_id)),createdAt:new Date(x.created_at).toISOString()}));const last=r.rows.at(-1);return {...meta,messages,nextCursor:r.rows.length===limit?Buffer.from(JSON.stringify([new Date(last.created_at).toISOString(),last.message_id])).toString('base64url'):null};}
 async function appendMessages(a,id,messages){account(a);conv(id);return tx(async c=>{const f=await c.query('SELECT deleted_at FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2 FOR UPDATE',[a,id]);if(!f.rowCount)throw new ConversationNotFoundError();if(f.rows[0].deleted_at)throw new ConversationDeletedError();let inserted=0;for(const m of messages){const date=new Date(m.createdAt);if(Number.isNaN(+date))throw new TypeError('Invalid date');const e=seal({role:m.role,content:m.content},key,ma(a,id,m.id));const r=await c.query('INSERT INTO masari_ai_conversation_messages(account_id,conversation_id,message_id,created_at,key_version,nonce,ciphertext,auth_tag) VALUES($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT(account_id,conversation_id,message_id) DO NOTHING',[a,id,m.id,date,e.version,e.nonce,e.ciphertext,e.tag]);inserted+=r.rowCount;}if(inserted)await c.query('UPDATE masari_ai_conversations SET revision=revision+1,updated_at=$3 WHERE account_id=$1 AND conversation_id=$2',[a,id,now()]);const r=await c.query('SELECT revision,updated_at FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2',[a,id]);return {inserted,revision:Number(r.rows[0].revision),updatedAt:new Date(r.rows[0].updated_at).toISOString()};});}
 async function renameConversation(a,id,{title:label,titleUpdatedAt}){account(a);conv(id);const date=new Date(titleUpdatedAt);if(Number.isNaN(+date))throw new TypeError('Invalid date');return tx(async c=>{const f=await c.query('SELECT conversation_id,revision,created_at,updated_at,title_updated_at,deleted_at,title_key_version,title_nonce,title_ciphertext,title_tag FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2 FOR UPDATE',[a,id]);if(!f.rowCount)throw new ConversationNotFoundError();const row=f.rows[0];if(row.deleted_at)throw new ConversationDeletedError();if(+date>+new Date(row.title_updated_at)){const e=title(a,id,label);const r=await c.query('UPDATE masari_ai_conversations SET revision=revision+1,updated_at=$3,title_updated_at=$4,title_key_version=$5,title_nonce=$6,title_ciphertext=$7,title_tag=$8 WHERE account_id=$1 AND conversation_id=$2 RETURNING conversation_id,revision,created_at,updated_at,title_updated_at,deleted_at,title_key_version,title_nonce,title_ciphertext,title_tag',[a,id,now(),date,e.version,e.nonce,e.ciphertext,e.tag]);return summary(a,r.rows[0]);}return summary(a,row);});}
 async function deleteConversation(a,id){account(a);conv(id);return tx(async c=>{const f=await c.query('SELECT deleted_at FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2 FOR UPDATE',[a,id]);if(!f.rowCount||f.rows[0].deleted_at)return false;await c.query('UPDATE masari_ai_conversations SET revision=revision+1,updated_at=$3,deleted_at=$3,title_key_version=NULL,title_nonce=NULL,title_ciphertext=NULL,title_tag=NULL WHERE account_id=$1 AND conversation_id=$2',[a,id,now()]);await c.query('DELETE FROM masari_ai_conversation_messages WHERE account_id=$1 AND conversation_id=$2',[a,id]);return true;});}
 return {listConversations,createConversation,getConversation,appendMessages,renameConversation,deleteConversation};
}
