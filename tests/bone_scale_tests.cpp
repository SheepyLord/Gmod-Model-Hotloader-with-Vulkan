// Bone scale (ADR 0376): ManipulateBoneScale on a carrier bone and a PMX bone's manual scale reach the drawn
// character. Reading a bone matrix keeps its column lengths, a collapsed or mirrored basis gives a proper rotation;
// a Source bone's scale scales the part it carries about the bone, along its axes, through the CPU and the hardware
// skinning alike; an unscaled pose publishes the same palette as before; a PMX bone's manual scale scales its own
// part inside the scale of the part it hangs from.
// Usage: mmdhl_bone_scale_tests <native-chain.pmx>
#include "runtime.hpp"
#include "rig.hpp"
#include "secondary.hpp"
#include "presentation_matrix.hpp"
#include "jobs.hpp"
#include <cstring>
#include <iostream>
#include "wide_main.hpp"
using namespace mmd;
namespace {
// A 3x4 bone matrix: the columns of `basis` scaled by `s`, and `origin`.
SourceBoneMatrix matrix(const btMatrix3x3& basis,const btVector3& s,const btVector3& origin){
 SourceBoneMatrix out{};for(int r=0;r<3;r++){for(int c=0;c<3;c++)out.m[r][c]=basis[r][c]*s[c];out.m[r][3]=origin[r];}return out;}
float angle(const btQuaternion& a,const btQuaternion& b){return 2*std::acos(std::min(1.f,std::fabs(a.normalized().dot(b.normalized()))));}
// Every vertex the renderer draws, where it draws it (Source units), and which ones it draws.
struct Drawn {std::vector<btVector3> at;std::vector<uint8_t> drawn;};
Drawn drawn(const Instance& p){Drawn d{std::vector<btVector3>(p.model->vertices.size()),std::vector<uint8_t>(p.model->vertices.size(),0)};
 p.drawnVertices([&](size_t i,const btVector3& v){d.at[i]=v;d.drawn[i]=1;});return d;}
// The worst distance between what is drawn and what is expected for each drawn vertex.
template<class Expect> double worst(const Drawn& now,const Drawn& before,Expect expect){double e=0;size_t n=0;
 for(size_t i=0;i<now.at.size();i++)if(now.drawn[i]&&before.drawn[i]){e=std::max(e,double((now.at[i]-expect(before.at[i])).length()));n++;}
 if(!n)throw std::runtime_error("no vertex is drawn");return e;}
}
int wmain(int argc,wchar_t** argv){try{
 if(argc<2)throw std::runtime_error("Usage: mmdhl_bone_scale_tests <native-chain.pmx>");
 int checks=0;auto check=[&](bool ok,const std::string& name){if(!ok)throw std::runtime_error(name);++checks;std::cout<<"PASS "<<name<<"\n";};

 // Reading a bone matrix.
 {const btQuaternion q(btVector3(.3f,.8f,-.2f).normalized(),1.1f);const btMatrix3x3 r(q);const btVector3 o(120,-40,7);
  auto plain=presentationBone(matrix(r,{1,1,1},o).m),scaled=presentationBone(matrix(r,{2,3,.5f},o).m);
  check(angle(plain.transform.getRotation(),q)<1e-4f&&(plain.transform.getOrigin()-o).length()<1e-4f&&!scaledBone(plain.scale),"an unscaled bone reads its rotation, position and a scale of 1");
  check(angle(scaled.transform.getRotation(),q)<1e-4f&&(scaled.scale-btVector3(2,3,.5f)).length()<1e-5f,"a scaled bone keeps its rotation and reads each axis's scale");
  check(scaled.transform.getRotation()==presentationTransform(matrix(r,{2,3,.5f},o).m).getRotation(),"the presentation's rotation is the one it read before");
  auto flat=presentationBone(matrix(r,{0,1,1},o).m);
  check(angle(flat.transform.getRotation(),q)<1e-4f&&flat.scale.x()==0,"an axis scaled to nothing takes its direction from the other two");
  const btQuaternion hint(btVector3(0,0,1),.4f);auto gone=presentationBone(matrix(r,{0,0,0},o).m,&hint);
  check(angle(gone.transform.getRotation(),hint)<1e-5f&&(gone.transform.getOrigin()-o).length()<1e-4f&&gone.scale.length()==0,"a bone scaled to nothing keeps the rotation it is given and its position");
  auto mirrored=presentationBone(matrix(r,{1,-2,1},o).m,&q);
  check(angle(mirrored.transform.getRotation(),q)<1e-4f&&(mirrored.scale-btVector3(1,2,1)).length()<1e-5f,"a mirrored bone reads as its rotation with the magnitudes");
  bool thrown=false;auto bad=matrix(r,{1,1,1},o);bad.m[1][1]=std::numeric_limits<float>::quiet_NaN();try{presentationBone(bad.m);}catch(const std::runtime_error&){thrown=true;}
  check(thrown,"a matrix that is not a number is refused");}

 auto model=parse(readFile(argv[1]));const auto& m=*model;
 int lower=-1,head=-1,cloth=-1;for(size_t i=0;i<m.bones.size();i++){if(m.bones[i].name=="lower body")lower=int(i);if(m.bones[i].name=="head")head=int(i);if(m.bones[i].name=="root")cloth=int(i);}
 check(lower>=0&&head>=0&&cloth>=0&&m.bones[size_t(cloth)].parent==lower,"the fixture's cloth hangs from the lower body");
 const btTransform placed(btQuaternion(btVector3(0,0,1),.7f)*btQuaternion(btVector3(1,0,0),.3f),btVector3(1200,-1600,40));
 for(int hardware=0;hardware<2;hardware++){
  const std::string label=hardware?"hardware skinning: ":"CPU skinning: ";
  World host;host.gpuSkinning=hardware;auto& p=host.get(host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}}));p.secondary.reset();
  const auto& rig=*p.sourceRig;const int pelvis=p.sourceControl[size_t(lower)],skull=p.sourceControl[size_t(head)];
  check(pelvis>=0&&skull>=0&&p.sourceControl[size_t(cloth)]<0,label+"the lower body and the head are driven, the cloth is not");
  std::vector<btTransform> pose;for(auto& bone:rig.bones)pose.push_back(placed*bone.rest);
  uint64_t frame=0;
  auto show=[&](const std::vector<btVector3>& scales){p.submitPresentationPose(pose,scales,double(frame+1),++frame);p.evaluate(false);p.poseDirty=true;p.publish(double(frame));return drawn(p);};
  std::vector<btVector3> ones(rig.bones.size(),btVector3(1,1,1));
  auto before=show({});auto palette=p.palette;
  check(p.snapshot->gpu==bool(hardware),label+"the pose publishes through that path");
  auto same=show(ones);
  check(p.bonePost.empty()&&p.palette.size()==palette.size()&&std::memcmp(p.palette.data(),palette.data(),palette.size()*sizeof(float))==0&&worst(same,before,[](const btVector3& v){return v;})==0,label+"a scale of 1 everywhere publishes the palette and vertices as before");
  const btVector3 pivot=pose[size_t(pelvis)].getOrigin();const btMatrix3x3 axes=pose[size_t(pelvis)].getBasis();
  auto scaleAbout=[&](const btVector3& s){return [=](const btVector3& v){return pivot+axes*(btVector3(s.x(),s.y(),s.z())*(axes.transpose()*(v-pivot)));};};
  for(auto s:{btVector3(2,2,2),btVector3(1,3,.5f),btVector3(0,0,0)}){
   auto scales=ones;scales[size_t(pelvis)]=s;auto now=show(scales);double e=worst(now,before,scaleAbout(s));
   std::cout<<"  "<<label<<"lower body scaled "<<s.x()<<" "<<s.y()<<" "<<s.z()<<": largest vertex error "<<e<<" Source units\n";
   check(e<2e-3,label+"the lower body's scale scales the cloth hanging from it about the bone, along its axes");}
  {auto scales=ones;scales[size_t(skull)]=btVector3(2,2,2);auto now=show(scales);
   check(!p.bonePost.empty()&&worst(now,before,[](const btVector3& v){return v;})<1e-4,label+"the head's scale leaves the cloth alone");}
  // The bones below a scaled carrier bone inherit its scale (the user, 2026-12-07): the head's PMX bone takes the scale
  // of the carrier bone above the head's, about that bone, then its own.
  {const int above=rig.bones[size_t(skull)].parent;check(above>=0,label+"the head's carrier bone has a parent");
   auto scales=ones;scales[size_t(above)]=btVector3(2,1.5f,1);scales[size_t(skull)]=btVector3(1.25f,1.25f,1.25f);show(scales);
   auto about=[&](int bone,const btVector3& s,const btVector3& v){const auto& o=pose[size_t(bone)].getOrigin();const auto& r=pose[size_t(bone)].getBasis();return o+r*(s*(r.transpose()*(v-o)));};
   const btVector3 probe=pose[size_t(skull)].getOrigin()+btVector3(3,-2,5);
   const btVector3 expected=about(above,btVector3(2,1.5f,1),about(skull,btVector3(1.25f,1.25f,1.25f),probe));
   const float* a=&p.bonePost[size_t(head)*12];btVector3 got;for(int r=0;r<3;r++)got[r]=a[r*4]*probe.x()+a[r*4+1]*probe.y()+a[r*4+2]*probe.z()+a[r*4+3];
   std::cout<<"  "<<label<<"head under a scaled carrier bone: "<<(got-expected).length()<<" Source units from the inherited scale\n";
   check((got-expected).length()<1e-3,label+"a carrier bone's scale reaches the bones below it");}
  // A PMX bone's manual scale: the cloth's own root, about its posed origin, inside the lower body's scale.
  show(ones);p.setBonePose(size_t(cloth),btTransform::getIdentity(),btVector3(2,2,2));
  const btVector3 root=p.placement*(toSource(p.global[size_t(cloth)].getOrigin())*p.scale)/Inch;
  {auto now=show(ones);double e=worst(now,before,[&](const btVector3& v){return root+(v-root)*2;});
   std::cout<<"  "<<label<<"cloth root scaled 2 by its manual pose: largest vertex error "<<e<<" Source units\n";
   check(e<2e-3,label+"a PMX bone's manual scale scales its part about the bone");}
  {auto scales=ones;scales[size_t(pelvis)]=btVector3(1,3,.5f);auto now=show(scales);auto outer=scaleAbout(btVector3(1,3,.5f));
   double e=worst(now,before,[&](const btVector3& v){return outer(root+(v-root)*2);});
   check(e<2e-3,label+"a manual scale is inside the scale of the part it hangs from");}
  p.setBonePose(size_t(cloth),btTransform::getIdentity(),btVector3(1,1,1));
  {auto now=show(ones);check(p.bonePost.empty()&&worst(now,before,[](const btVector3& v){return v;})<1e-5,label+"a scale set back to 1 draws the character as before");}
 }
 shutdownJobs();std::cout<<checks<<" bone scale checks passed\n";return 0;
}catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";shutdownJobs();return 1;}}
