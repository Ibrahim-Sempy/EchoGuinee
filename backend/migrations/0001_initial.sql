-- EchoGuinée : schéma initial PostgreSQL (généré depuis app/models.py)
BEGIN;
CREATE TABLE consent_documents (
	id SERIAL NOT NULL, 
	version VARCHAR(16) NOT NULL, 
	title VARCHAR(160) NOT NULL, 
	body TEXT NOT NULL, 
	is_current BOOLEAN NOT NULL, 
	published_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	UNIQUE (version)
);

CREATE TABLE images (
	id SERIAL NOT NULL, 
	storage_key VARCHAR(255) NOT NULL, 
	concept VARCHAR(120) NOT NULL, 
	alt_fr VARCHAR(255) NOT NULL, 
	license VARCHAR(120), 
	PRIMARY KEY (id)
);

CREATE TABLE intents (
	id SERIAL NOT NULL, 
	code VARCHAR(64) NOT NULL, 
	domain VARCHAR(32) NOT NULL, 
	label_fr VARCHAR(160) NOT NULL, 
	parameters JSONB NOT NULL, 
	PRIMARY KEY (id), 
	UNIQUE (code)
);

CREATE TABLE languages (
	id SERIAL NOT NULL, 
	iso_code VARCHAR(8) NOT NULL, 
	name_fr VARCHAR(80) NOT NULL, 
	native_name VARCHAR(80) NOT NULL, 
	is_active BOOLEAN NOT NULL, 
	collection_enabled BOOLEAN NOT NULL, 
	sort_order INTEGER NOT NULL, 
	target_recordings INTEGER NOT NULL, 
	PRIMARY KEY (id), 
	UNIQUE (iso_code)
);

CREATE TABLE users (
	id UUID NOT NULL, 
	pseudonym VARCHAR(32) NOT NULL, 
	username VARCHAR(64), 
	password_hash VARCHAR(255), 
	is_active BOOLEAN NOT NULL, 
	is_minor BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	UNIQUE (pseudonym), 
	UNIQUE (username)
);

CREATE TABLE auth_tokens (
	id SERIAL NOT NULL, 
	user_id UUID NOT NULL, 
	token_hash VARCHAR(64) NOT NULL, 
	kind VARCHAR(16) NOT NULL, 
	label VARCHAR(120), 
	scopes JSONB NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	expires_at TIMESTAMP WITH TIME ZONE, 
	revoked_at TIMESTAMP WITH TIME ZONE, 
	last_used_at TIMESTAMP WITH TIME ZONE, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_auth_tokens_kind CHECK (kind IN ('device', 'staff', 'partner')), 
	FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE, 
	UNIQUE (token_hash)
);

CREATE INDEX ix_auth_tokens_user_id ON auth_tokens (user_id);
CREATE TABLE corpus_exports (
	id UUID NOT NULL, 
	created_by UUID NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	purpose VARCHAR(16) NOT NULL, 
	filters JSONB NOT NULL, 
	record_count INTEGER NOT NULL, 
	excluded_count INTEGER NOT NULL, 
	report JSONB NOT NULL, 
	sha256 VARCHAR(64), 
	storage_key VARCHAR(255), 
	PRIMARY KEY (id), 
	FOREIGN KEY(created_by) REFERENCES users (id)
);

CREATE TABLE instruction_audios (
	id SERIAL NOT NULL, 
	key VARCHAR(64) NOT NULL, 
	language_id INTEGER NOT NULL, 
	storage_key VARCHAR(255) NOT NULL, 
	transcript TEXT, 
	PRIMARY KEY (id), 
	UNIQUE (key, language_id), 
	FOREIGN KEY(language_id) REFERENCES languages (id) ON DELETE CASCADE
);

CREATE TABLE language_variants (
	id SERIAL NOT NULL, 
	language_id INTEGER NOT NULL, 
	code VARCHAR(32) NOT NULL, 
	name VARCHAR(80) NOT NULL, 
	PRIMARY KEY (id), 
	UNIQUE (language_id, code), 
	FOREIGN KEY(language_id) REFERENCES languages (id) ON DELETE CASCADE
);

CREATE TABLE prompts (
	id SERIAL NOT NULL, 
	kind VARCHAR(16) NOT NULL, 
	domain VARCHAR(32) NOT NULL, 
	text_ref TEXT, 
	text_ref_language_id INTEGER, 
	intent_id INTEGER, 
	params JSONB NOT NULL, 
	image_id INTEGER, 
	is_active BOOLEAN NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_prompts_kind CHECK (kind IN ('sentence', 'image', 'free', 'quiz', 'game')), 
	FOREIGN KEY(text_ref_language_id) REFERENCES languages (id), 
	FOREIGN KEY(intent_id) REFERENCES intents (id), 
	FOREIGN KEY(image_id) REFERENCES images (id)
);

CREATE TABLE pseudonym_changes (
	id SERIAL NOT NULL, 
	user_id UUID NOT NULL, 
	"old" VARCHAR(32) NOT NULL, 
	"new" VARCHAR(32) NOT NULL, 
	by_staff BOOLEAN NOT NULL, 
	changed_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
);

CREATE INDEX ix_pseudonym_changes_user_id ON pseudonym_changes (user_id);
CREATE TABLE quiz_answers (
	id SERIAL NOT NULL, 
	user_id UUID NOT NULL, 
	question_id VARCHAR(40) NOT NULL, 
	kind VARCHAR(10) NOT NULL, 
	correct BOOLEAN NOT NULL, 
	coins INTEGER NOT NULL, 
	offline BOOLEAN NOT NULL, 
	answered_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
);

CREATE INDEX ix_quiz_answers_question_id ON quiz_answers (question_id);
CREATE INDEX ix_quiz_answers_answered_at ON quiz_answers (answered_at);
CREATE INDEX ix_quiz_answers_user_id ON quiz_answers (user_id);
CREATE TABLE referrals (
	referee_user_id UUID NOT NULL, 
	referrer_user_id UUID NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	rewarded_at TIMESTAMP WITH TIME ZONE, 
	PRIMARY KEY (referee_user_id), 
	FOREIGN KEY(referee_user_id) REFERENCES users (id) ON DELETE CASCADE, 
	FOREIGN KEY(referrer_user_id) REFERENCES users (id) ON DELETE CASCADE
);

CREATE INDEX ix_referrals_referrer_user_id ON referrals (referrer_user_id);
CREATE TABLE text_contributions (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	language_id INTEGER NOT NULL, 
	kind VARCHAR(24) NOT NULL, 
	text TEXT NOT NULL, 
	source_text TEXT, 
	source_language_id INTEGER, 
	intent_id INTEGER, 
	image_id INTEGER, 
	status VARCHAR(16) NOT NULL, 
	reviewed_by UUID, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_text_contributions_kind CHECK (kind IN ('word', 'phrase', 'synonym', 'proverb', 'spelling_variant', 'translation', 'expression', 'image_description')), 
	CONSTRAINT ck_text_contributions_status CHECK (status IN ('proposed', 'validated', 'rejected')), 
	FOREIGN KEY(user_id) REFERENCES users (id), 
	FOREIGN KEY(language_id) REFERENCES languages (id), 
	FOREIGN KEY(source_language_id) REFERENCES languages (id), 
	FOREIGN KEY(intent_id) REFERENCES intents (id), 
	FOREIGN KEY(image_id) REFERENCES images (id), 
	FOREIGN KEY(reviewed_by) REFERENCES users (id)
);

CREATE INDEX ix_text_contributions_user_id ON text_contributions (user_id);
CREATE TABLE user_roles (
	user_id UUID NOT NULL, 
	role VARCHAR(16) NOT NULL, 
	PRIMARY KEY (user_id, role), 
	CONSTRAINT ck_user_roles_role CHECK (role IN ('contributor', 'annotator', 'validator', 'admin', 'partner')), 
	FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
);

CREATE TABLE speakers (
	id UUID NOT NULL, 
	code VARCHAR(16) NOT NULL, 
	user_id UUID, 
	gender VARCHAR(1), 
	age_band VARCHAR(8), 
	region VARCHAR(64), 
	prefecture VARCHAR(64), 
	mother_language_id INTEGER, 
	variant_id INTEGER, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_speakers_gender CHECK (gender IN ('F', 'M', 'X')), 
	CONSTRAINT ck_speakers_age_band CHECK (age_band IN ('18-29', '30-49', '50-64', '65+')), 
	UNIQUE (code), 
	UNIQUE (user_id), 
	FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE SET NULL, 
	FOREIGN KEY(mother_language_id) REFERENCES languages (id), 
	FOREIGN KEY(variant_id) REFERENCES language_variants (id)
);

CREATE TABLE consents (
	id UUID NOT NULL, 
	speaker_id UUID NOT NULL, 
	document_id INTEGER NOT NULL, 
	uses JSONB NOT NULL, 
	adult_confirmed BOOLEAN NOT NULL, 
	method VARCHAR(16) NOT NULL, 
	granted_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	withdrawn_at TIMESTAMP WITH TIME ZONE, 
	withdrawal_code_hash VARCHAR(64) NOT NULL, 
	evidence JSONB NOT NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(speaker_id) REFERENCES speakers (id) ON DELETE CASCADE, 
	FOREIGN KEY(document_id) REFERENCES consent_documents (id)
);

CREATE INDEX ix_consents_speaker_id ON consents (speaker_id);
CREATE TABLE recordings (
	id UUID NOT NULL, 
	code VARCHAR(24) NOT NULL, 
	speaker_id UUID NOT NULL, 
	consent_id UUID NOT NULL, 
	contributor_user_id UUID NOT NULL, 
	language_id INTEGER NOT NULL, 
	variant_id INTEGER, 
	prompt_id INTEGER, 
	mode VARCHAR(16) NOT NULL, 
	context JSONB NOT NULL, 
	storage_key VARCHAR(255) NOT NULL, 
	sha256 VARCHAR(64) NOT NULL, 
	size_bytes INTEGER NOT NULL, 
	duration_s FLOAT NOT NULL, 
	sample_rate INTEGER NOT NULL, 
	channels INTEGER NOT NULL, 
	sample_width INTEGER NOT NULL, 
	speech_start_s FLOAT, 
	speech_end_s FLOAT, 
	quality JSONB NOT NULL, 
	status VARCHAR(24) NOT NULL, 
	client_created_at TIMESTAMP WITH TIME ZONE, 
	received_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_recordings_status CHECK (status IN ('pending_annotation', 'annotated', 'validated', 'rejected', 'withdrawn')), 
	CONSTRAINT ck_recordings_mode CHECK (mode IN ('guided', 'free', 'image', 'game', 'quiz', 'tale')), 
	CONSTRAINT ck_recordings_duration CHECK (duration_s > 0), 
	UNIQUE (code), 
	FOREIGN KEY(speaker_id) REFERENCES speakers (id), 
	FOREIGN KEY(consent_id) REFERENCES consents (id), 
	FOREIGN KEY(contributor_user_id) REFERENCES users (id), 
	FOREIGN KEY(language_id) REFERENCES languages (id), 
	FOREIGN KEY(variant_id) REFERENCES language_variants (id), 
	FOREIGN KEY(prompt_id) REFERENCES prompts (id), 
	UNIQUE (sha256)
);

CREATE INDEX ix_recordings_speaker_id ON recordings (speaker_id);
CREATE INDEX ix_recordings_consent_id ON recordings (consent_id);
CREATE INDEX ix_recordings_language_id ON recordings (language_id);
CREATE INDEX ix_recordings_status ON recordings (status);
CREATE INDEX ix_recordings_contributor_user_id ON recordings (contributor_user_id);
CREATE TABLE withdrawal_requests (
	id SERIAL NOT NULL, 
	consent_id UUID NOT NULL, 
	requested_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	processed_at TIMESTAMP WITH TIME ZONE, 
	recordings_affected INTEGER NOT NULL, 
	channel VARCHAR(32) NOT NULL, 
	PRIMARY KEY (id), 
	FOREIGN KEY(consent_id) REFERENCES consents (id)
);

CREATE TABLE annotations (
	id SERIAL NOT NULL, 
	recording_id UUID NOT NULL, 
	author_user_id UUID NOT NULL, 
	source VARCHAR(16) NOT NULL, 
	transcription TEXT, 
	translation_fr TEXT, 
	intent_id INTEGER, 
	params JSONB NOT NULL, 
	speech_start_s FLOAT, 
	speech_end_s FLOAT, 
	notes TEXT, 
	is_current BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_annotations_source CHECK (source IN ('contributor', 'annotator')), 
	FOREIGN KEY(recording_id) REFERENCES recordings (id) ON DELETE CASCADE, 
	FOREIGN KEY(author_user_id) REFERENCES users (id), 
	FOREIGN KEY(intent_id) REFERENCES intents (id)
);

CREATE INDEX ix_annotations_recording_id ON annotations (recording_id);
CREATE TABLE reward_events (
	id SERIAL NOT NULL, 
	user_id UUID NOT NULL, 
	recording_id UUID, 
	reason VARCHAR(32) NOT NULL, 
	xp INTEGER NOT NULL, 
	coins INTEGER NOT NULL, 
	status VARCHAR(16) NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	settled_at TIMESTAMP WITH TIME ZONE, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_reward_events_status CHECK (status IN ('pending', 'confirmed', 'cancelled')), 
	UNIQUE (user_id, recording_id, reason), 
	FOREIGN KEY(user_id) REFERENCES users (id), 
	FOREIGN KEY(recording_id) REFERENCES recordings (id) ON DELETE SET NULL
);

CREATE INDEX ix_reward_events_user_id ON reward_events (user_id);
CREATE TABLE validations (
	id SERIAL NOT NULL, 
	recording_id UUID NOT NULL, 
	annotation_id INTEGER, 
	validator_user_id UUID NOT NULL, 
	decision VARCHAR(24) NOT NULL, 
	reason TEXT, 
	created_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	PRIMARY KEY (id), 
	CONSTRAINT ck_validations_decision CHECK (decision IN ('approve', 'reject_audio', 'reject_annotation')), 
	UNIQUE (annotation_id, validator_user_id), 
	FOREIGN KEY(recording_id) REFERENCES recordings (id) ON DELETE CASCADE, 
	FOREIGN KEY(annotation_id) REFERENCES annotations (id), 
	FOREIGN KEY(validator_user_id) REFERENCES users (id)
);

CREATE INDEX ix_validations_recording_id ON validations (recording_id);
COMMIT;
