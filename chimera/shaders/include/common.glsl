#ifndef CHIMERA_COMMON_GLSL
#define CHIMERA_COMMON_GLSL

#define CHIMERA_PI 3.14159265359
#define CHIMERA_INV_PI 0.31830988618

// Octahedral normal encoding/decoding (maps unit sphere -> [-1, 1]^2)
vec2 oct_sign_not_zero(vec2 v) {
    return vec2(v.x >= 0.0 ? 1.0 : -1.0, v.y >= 0.0 ? 1.0 : -1.0);
}

vec2 oct_encode(vec3 n) {
    float inv_l1 = 1.0 / max(abs(n.x) + abs(n.y) + abs(n.z), 1e-6);
    vec2 p = n.xy * inv_l1;
    if (n.z < 0.0) {
        p = (1.0 - abs(p.yx)) * oct_sign_not_zero(p);
    }
    return p;
}

vec3 oct_decode(vec2 f) {
    vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
    float t = max(-n.z, 0.0);
    n.x += (n.x >= 0.0) ? -t : t;
    n.y += (n.y >= 0.0) ? -t : t;
    return normalize(n);
}

// Depth & view-space reconstruction (proj_params = vec4(P00, P11, P22, P32))
float linearize_depth(float raw_d, vec4 proj_params) {
    float ndc_z = raw_d * 2.0 - 1.0;
    float denom = ndc_z + proj_params.z;
    return proj_params.w / min(denom, -0.0001);
}

vec3 reconstruct_view_pos(vec2 uv, float raw_d, vec4 proj_params) {
    float view_z = -linearize_depth(raw_d, proj_params);
    vec2 ndc = uv * 2.0 - 1.0;
    float vx = (ndc.x * (-view_z)) / max(proj_params.x, 0.0001);
    float vy = (ndc.y * (-view_z)) / max(proj_params.y, 0.0001);
    return vec3(vx, vy, view_z);
}

vec2 project_to_uv(vec3 view_pos, vec4 proj_params) {
    float inv_z = 1.0 / max(-view_pos.z, 0.001);
    vec2 ndc = vec2(view_pos.x * proj_params.x, view_pos.y * proj_params.y) * inv_z;
    return ndc * 0.5 + 0.5;
}

// Noise & hashing
float ign(vec2 frag_xy) {
    return fract(52.9829189 * fract(dot(frag_xy, vec2(0.06711056, 0.00583715))));
}

float hash13(vec3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return fract((p3.x + p3.y) * p3.z);
}

float hash31(vec3 p) {
    return hash13(p);
}

float luma(vec3 c) {
    return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// Shading model ID packing (0..15) in RGBA8 alpha
float pack_shading_id(float id) {
    return clamp(floor(id + 0.5), 0.0, 15.0) / 15.0;
}

int unpack_shading_id(float a) {
    return int(clamp(floor(a * 15.0 + 0.5), 0.0, 15.0));
}

// GGX PBR BRDF helpers
float distribution_ggx(vec3 N, vec3 H, float roughness) {
    float a = roughness * roughness;
    float a2 = a * a;
    float NdotH = max(dot(N, H), 0.0);
    float NdotH2 = NdotH * NdotH;
    float denom = (NdotH2 * (a2 - 1.0) + 1.0);
    return a2 / max(CHIMERA_PI * denom * denom, 1e-5);
}

float geometry_schlick_ggx(float NdotV, float roughness) {
    float r = roughness + 1.0;
    float k = (r * r) * 0.125;
    return NdotV / max(NdotV * (1.0 - k) + k, 1e-5);
}

float geometry_smith(vec3 N, vec3 V, vec3 L, float roughness) {
    float NdotV = max(dot(N, V), 0.0);
    float NdotL = max(dot(N, L), 0.0);
    return geometry_schlick_ggx(NdotV, roughness) * geometry_schlick_ggx(NdotL, roughness);
}

vec3 fresnel_schlick(float cos_theta, vec3 F0) {
    return F0 + (1.0 - F0) * pow(clamp(1.0 - cos_theta, 0.0, 1.0), 5.0);
}

vec3 fresnel_schlick_roughness(float cos_theta, vec3 F0, float roughness) {
    return F0 + (max(vec3(1.0 - roughness), F0) - F0) * pow(clamp(1.0 - cos_theta, 0.0, 1.0), 5.0);
}

#endif // CHIMERA_COMMON_GLSL
