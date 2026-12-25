use std::slice;
use windows::{
    Win32::{
        Foundation::{E_FAIL, E_INVALIDARG, HWND},
        Networking::WindowsWebServices::{
            WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS, WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS_VERSION_3, WEBAUTHN_CLIENT_DATA,
            WEBAUTHN_CLIENT_DATA_CURRENT_VERSION, WEBAUTHN_COSE_CREDENTIAL_PARAMETER, WEBAUTHN_COSE_CREDENTIAL_PARAMETER_CURRENT_VERSION,
            WEBAUTHN_COSE_CREDENTIAL_PARAMETERS, WEBAUTHN_CREDENTIAL_ATTESTATION, WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY,
            WEBAUTHN_RP_ENTITY_INFORMATION, WEBAUTHN_RP_ENTITY_INFORMATION_CURRENT_VERSION, WEBAUTHN_USER_ENTITY_INFORMATION,
            WEBAUTHN_USER_ENTITY_INFORMATION_CURRENT_VERSION, WebAuthNAuthenticatorMakeCredential, WebAuthNCancelCurrentOperation,
            WebAuthNFreeCredentialAttestation, WebAuthNGetApiVersionNumber, WebAuthNGetCancellationId,
        },
    },
    core::{GUID, HSTRING, PCWSTR, Result},
};

const FIELD_LIMIT: u32 = 64 << 10;

pub struct PasskeyRequest {
    pub relying_party: String,
    pub user: Vec<u8>,
    pub user_name: String,
    pub client_data: Vec<u8>,
    pub hash_algorithm: String,
    pub algorithms: Vec<i32>,
    pub resident_key: bool,
    pub user_verification: u32,
    pub attestation: u32,
    pub timeout: u32,
}

#[derive(Debug, PartialEq)]
pub struct CreatedPasskey {
    pub credential: Vec<u8>,
    pub attestation: Vec<u8>,
}

struct Answer(*mut WEBAUTHN_CREDENTIAL_ATTESTATION);

impl Drop for Answer {
    fn drop(&mut self) {
        unsafe { WebAuthNFreeCredentialAttestation(Some(self.0)) };
    }
}

pub fn is_supported() -> bool {
    unsafe { WebAuthNGetApiVersionNumber() > 0 }
}

pub fn cancellation() -> Result<GUID> {
    unsafe { WebAuthNGetCancellationId() }
}

pub fn close(cancellation: &GUID) {
    let _ = unsafe { WebAuthNCancelCurrentOperation(cancellation) };
}

unsafe fn copied(data: *const u8, length: u32) -> Option<Vec<u8>> {
    let is_usable = !data.is_null() && (1..=FIELD_LIMIT).contains(&length);
    is_usable.then(|| unsafe { slice::from_raw_parts(data, length as usize) }.to_vec())
}

unsafe fn read(answer: &WEBAUTHN_CREDENTIAL_ATTESTATION) -> Option<CreatedPasskey> {
    unsafe {
        Some(CreatedPasskey {
            credential: copied(answer.pbCredentialId, answer.cbCredentialId)?,
            attestation: copied(answer.pbAttestationObject, answer.cbAttestationObject)?,
        })
    }
}

fn length(bytes: &[u8]) -> Result<u32> {
    u32::try_from(bytes.len()).map_err(|_| E_INVALIDARG.into())
}

pub fn create(window: u64, request: &PasskeyRequest, cancellation: &GUID) -> Result<CreatedPasskey> {
    let relying_party = HSTRING::from(&request.relying_party);
    let user_name = HSTRING::from(&request.user_name);
    let hash_algorithm = HSTRING::from(&request.hash_algorithm);
    let mut cancellation = *cancellation;
    let mut algorithms: Vec<_> = request
        .algorithms
        .iter()
        .map(|algorithm| WEBAUTHN_COSE_CREDENTIAL_PARAMETER {
            dwVersion: WEBAUTHN_COSE_CREDENTIAL_PARAMETER_CURRENT_VERSION,
            pwszCredentialType: WEBAUTHN_CREDENTIAL_TYPE_PUBLIC_KEY,
            lAlg: *algorithm,
        })
        .collect();
    let service = WEBAUTHN_RP_ENTITY_INFORMATION {
        dwVersion: WEBAUTHN_RP_ENTITY_INFORMATION_CURRENT_VERSION,
        pwszId: PCWSTR(relying_party.as_ptr()),
        pwszName: PCWSTR(relying_party.as_ptr()),
        pwszIcon: PCWSTR::null(),
    };
    let user = WEBAUTHN_USER_ENTITY_INFORMATION {
        dwVersion: WEBAUTHN_USER_ENTITY_INFORMATION_CURRENT_VERSION,
        cbId: length(&request.user)?,
        pbId: request.user.as_ptr().cast_mut(),
        pwszName: PCWSTR(user_name.as_ptr()),
        pwszIcon: PCWSTR::null(),
        pwszDisplayName: PCWSTR(user_name.as_ptr()),
    };
    let accepted = WEBAUTHN_COSE_CREDENTIAL_PARAMETERS {
        cCredentialParameters: u32::try_from(algorithms.len()).map_err(|_| E_INVALIDARG)?,
        pCredentialParameters: algorithms.as_mut_ptr(),
    };
    let client_data = WEBAUTHN_CLIENT_DATA {
        dwVersion: WEBAUTHN_CLIENT_DATA_CURRENT_VERSION,
        cbClientDataJSON: length(&request.client_data)?,
        pbClientDataJSON: request.client_data.as_ptr().cast_mut(),
        pwszHashAlgId: PCWSTR(hash_algorithm.as_ptr()),
    };
    let options = WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS {
        dwVersion: WEBAUTHN_AUTHENTICATOR_MAKE_CREDENTIAL_OPTIONS_VERSION_3,
        dwTimeoutMilliseconds: request.timeout,
        bRequireResidentKey: request.resident_key.into(),
        dwUserVerificationRequirement: request.user_verification,
        dwAttestationConveyancePreference: request.attestation,
        pCancellationId: &mut cancellation,
        ..Default::default()
    };
    unsafe {
        let answer = Answer(WebAuthNAuthenticatorMakeCredential(HWND(window as _), &service, &user, &accepted, &client_data, Some(&options))?);
        answer.0.as_ref().and_then(|answer| read(answer)).ok_or_else(|| E_FAIL.into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ptr::null;

    #[test]
    fn windows_offers_passkeys_and_distinct_cancellations() {
        assert!(is_supported());
        assert_ne!(cancellation().unwrap(), cancellation().unwrap());
    }

    #[test]
    fn an_answer_is_copied() {
        let (mut credential, mut attestation) = ([1_u8, 2, 3], [9_u8, 1, 2, 3]);
        let answer = WEBAUTHN_CREDENTIAL_ATTESTATION {
            cbCredentialId: 3,
            pbCredentialId: credential.as_mut_ptr(),
            cbAttestationObject: 4,
            pbAttestationObject: attestation.as_mut_ptr(),
            ..Default::default()
        };
        assert_eq!(unsafe { read(&answer) }, Some(CreatedPasskey { credential: vec![1, 2, 3], attestation: vec![9, 1, 2, 3] }));
        assert_eq!(unsafe { read(&WEBAUTHN_CREDENTIAL_ATTESTATION { cbAttestationObject: 0, ..answer }) }, None);
        assert_eq!(unsafe { read(&WEBAUTHN_CREDENTIAL_ATTESTATION::default()) }, None);
    }

    #[test]
    fn broken_fields_are_not_read() {
        let byte = [1_u8];
        unsafe {
            assert_eq!(copied(null(), 4), None);
            assert_eq!(copied(byte.as_ptr(), 0), None);
            assert_eq!(copied(byte.as_ptr(), FIELD_LIMIT + 1), None);
            assert_eq!(copied(byte.as_ptr(), 1), Some(vec![1]));
        }
    }
}