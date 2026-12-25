#include "runtime.hpp"
#include "secondary.hpp"
#include "rig.hpp"
#include "jobs.hpp"
#include "mesh_topology.hpp"
#include "vertex_upload.hpp"
#include <atomic>
#include <iostream>
using namespace mmd;
int main(int argc,char** argv){try{
 if(argc<2||argc>3)throw std::runtime_error("Pass the cloth fixture and optional broadphase");if(argc==3)setSecondaryBroadphaseDefault(argv[2]);auto model=parse(readFile(argv[1]));
 int checks=0;auto check=[&](bool ok,const char* name){if(!ok)throw std::runtime_error(name);++checks;std::cout<<"PASS "<<name<<"\n";};
 {
  nanoem_rsize_t count=0;
  const auto source=nanoemModelGetAllVertexObjects(model->source,&count);
  bool same=count==model->vertices.size();
  for(size_t i=0;i<count&&same;i++){
   const auto* extra=nanoemModelVertexGetAdditionalUV(source[i],0);
   const std::array<float,2> expected=extra?std::array<float,2>{extra[0],extra[1]}:std::array<float,2>{};
   same=model->vertices[i].uv1==expected;
  }
  check(same,"the smaller CPU vertex keeps both displayed components of the first additional UV set");
 }
 alignas(16) float upload[16]{};DrawVertex v{};v.x=1;v.y=2;v.z=3;v.nx=4;v.ny=5;v.nz=6;v.u=7;v.v=8;v.tx=9;v.ty=10;v.tz=11;v.tw=-1;
 streamSourceVertex(upload,v);_mm_sfence();uint32_t color;std::memcpy(&color,upload+6,4);
 check(upload[0]==1&&upload[3]==4&&upload[4]==5&&upload[5]==6&&color==0xffffffff&&upload[7]==7&&upload[8]==8&&upload[9]==9&&upload[10]==10&&upload[11]==11&&upload[12]==-1&&upload[13]==0&&upload[14]==0&&upload[15]==0,"streamed Source vertex layout preserves positions, normals, UVs, tangents and color");
 {
  // Source may supply a dummy pointer for an absent field. A diagnostic
  // offset is valid only if the field advances with and fits inside a vertex.
  unsigned char vertex[64]{},dummy[16]{};
  check(vertexFieldOffset(vertex,vertex+12,36,36,12)==12&&vertexFieldOffset(vertex,vertex+24,36,36,4)==24&&
        vertexFieldOffset(vertex,vertex+28,36,36,8)==28&&vertexFieldOffset(vertex,vertex+36,64,64,16)==36,
        "active vertex fields report their exact byte offsets");
  check(!vertexFieldOffset(vertex,dummy,36,0,16)&&!vertexFieldOffset(vertex,nullptr,36,0,16)&&
        !vertexFieldOffset(vertex,vertex+36,36,36,16)&&!vertexFieldOffset(vertex,vertex+28,36,36,12)&&
        !vertexFieldOffset(vertex,vertex+24,36,0,4)&&!vertexFieldOffset(vertex+8,vertex,36,36,4)&&
        !vertexFieldOffset(vertex,vertex+16,36,36,0)&&!vertexFieldOffset(vertex,vertex+16,-1,-1,4),
        "unused, unrelated and out-of-range vertex fields report zero");
 }
 {
  // The fixed-function material reads nine words, including colour, even when
  // the engine requests a padded stride. Test every tail after the last group
  // of four, a whole dirty span, a non-sequential gather and both guard words.
  std::vector<DrawVertex> verts(997);std::vector<unsigned> ids(8195);
  uint32_t bits=1;
  for(auto& vert:verts){
   uint32_t words[16];
   for(auto& word:words){bits=1664525u*bits+1013904223u;word=bits;}
   std::memcpy(&vert,words,sizeof vert);
  }
  for(size_t i=0;i<ids.size();i++)ids[i]=unsigned((i*87)%verts.size());
  bool intact=true;
  for(unsigned stride:{9u,12u})for(unsigned count:{0u,1u,2u,3u,4u,5u,6u,7u,8191u,8192u,8193u,8194u,8195u}){
   std::vector<float> words(size_t(count)*stride+12,-2.f);
   auto* dst=words.data()+1;
   while(reinterpret_cast<uintptr_t>(dst)%16)++dst;
   if(stride==9)streamFixedVertices(dst,std::span<const unsigned>(ids).first(count),verts);
   else for(unsigned i=0;i<count;i++)streamPaddedFixedVertex(dst+i*stride,verts[ids[i]]);
   _mm_sfence();
   intact&=dst[-1]==-2.f&&dst[count*stride]==-2.f;
   for(unsigned i=0;i<count;i++){
    intact&=std::memcmp(dst+i*stride,&verts[ids[i]],36)==0;
    for(unsigned j=9;j<stride;j++)intact&=dst[i*stride+j]==0.f;
   }
  }
  check(intact,"fixed-function uploads retain all 36 requested bytes without touching adjacent vertices");
 }
 {
  // Compressed common vertex: positions, colour and UV bit-exact at their offsets;
  // normal and tangent survive Source's UBYTE4 encode and shader decode closely.
  alignas(16) float compact[8]{};streamCompactVertex(compact,v);_mm_sfence();uint32_t packed,colour;std::memcpy(&packed,compact+3,4);std::memcpy(&colour,compact+4,4);
  check(compact[0]==1&&compact[1]==2&&compact[2]==3&&colour==0xffffffff&&compact[5]==7&&compact[6]==8&&compact[7]==0,"compact Source vertex keeps position, colour and UV at the 32-byte layout offsets");
  uint32_t seed=7;auto next=[&]{seed=seed*1664525u+1013904223u;return float(seed>>8)/float(1u<<24)*2-1;};
  double worstNormal=0,worstTangent=0;bool signs=true;
  for(int i=0;i<20000;i++){DrawVertex r{};btVector3 n(next(),next(),next()),t(next(),next(),next());if(n.length2()<1e-4f||t.length2()<1e-4f)continue;n.normalize();t.normalize();
   r.nx=n.x();r.ny=n.y();r.nz=n.z();r.tx=t.x();r.ty=t.y();r.tz=t.z();r.tw=i%2?-1.f:1.f;uint32_t bits=packNormalTangent(r);float dn[3],dt[3],sign=0;unpackUbyte4(bits,false,dn);unpackUbyte4(bits,true,dt,&sign);
   worstNormal=std::max(worstNormal,double(btVector3(dn[0],dn[1],dn[2]).angle(n)));worstTangent=std::max(worstTangent,double(btVector3(dt[0],dt[1],dt[2]).angle(t)));signs=signs&&sign==r.tw;}
  std::cout<<"compact normal error max "<<worstNormal*SIMD_DEGS_PER_RAD<<" deg, tangent "<<worstTangent*SIMD_DEGS_PER_RAD<<" deg\n";
  check(worstNormal*SIMD_DEGS_PER_RAD<2.2&&worstTangent*SIMD_DEGS_PER_RAD<2.2&&signs,"compressed normals and tangents decode within 2.2 degrees and keep the binormal sign");
 }
 Model topologyModel;topologyModel.materials.resize(11);
 for(unsigned i=0;i<11;i++){auto& m=topologyModel.materials[i];m.first=unsigned(topologyModel.indices.size());m.count=81003;for(unsigned k=0;k<m.count;k++)topologyModel.indices.push_back((k+i*17999)%190000);}
 auto topology=batchTopology(topologyModel);bool exact=true;
 for(size_t i=0;i<topology.parts.size();i++){unsigned index=topologyModel.materials[i].first;for(auto range:topology.parts[i]){auto& chunk=topology.chunks[range.chunk];for(unsigned k=range.first;k<range.first+range.count;k++)exact=exact&&chunk.vertices[chunk.indices[k]]==topologyModel.indices[index++];}exact=exact&&index==topologyModel.materials[i].first+topologyModel.materials[i].count;}
 check(exact,"batched material ranges preserve every triangle and vertex index in order");
 bool bounded=true;for(auto& chunk:topology.chunks)bounded=bounded&&chunk.vertices.size()<=32760&&chunk.indices.size()<=60000&&chunk.indices.size()%3==0;
 check(bounded,"shared render chunks stay within Source vertex and index limits");
 // A reused lookup may contain slots from any preceding model or part. Compare
 // the exact local numbering, winding and draw order to an independent map.
 {
  PartTopologyScratch scratch;
  Model m;m.vertices.resize(54000);m.bones.resize(127);
  for(unsigned i=0;i<m.vertices.size();++i){
   m.vertices[i].bones={int(i%127),int(i%11),-1,int(i%127)};
   m.indices.push_back(i);m.indices.push_back((i*11)%177);m.indices.push_back((i*43)%54000);
  }
  bool same=true,covered=true;
  for(unsigned count:{54000u,18000u,3u,0u})for(bool reverse:{false,true})for(unsigned divisor:{1u,3u,23u})for(bool ids:{false,true}){
   const unsigned first=reverse?12003u:0u;
   auto keep=[&](unsigned t){return t%divisor==0;};
   auto chunk=scratch.build(m,first,count,reverse,ids,keep);
   std::unordered_map<unsigned,unsigned short> map;
   DrawChunk expected;
   for(unsigned at=first;at<first+count;at+=3)if(keep(at/3)){
    if(ids)expected.triangles.push_back(at/3);
    for(unsigned k=0;k<3;k++){
     const auto index=m.indices[at+(reverse?2-k:k)];
     auto [entry,added]=map.emplace(index,static_cast<unsigned short>(expected.vertices.size()));
     if(added)expected.vertices.push_back(index);
     expected.indices.push_back(entry->second);
    }
   }
   same&=chunk.indices==expected.indices&&chunk.vertices==expected.vertices&&chunk.triangles==expected.triangles;
   for(size_t start=0;start<chunk.vertices.size();start+=8192){
    const auto vertices=std::span<const unsigned>(chunk.vertices).subspan(start,std::min<size_t>(8192,chunk.vertices.size()-start));
    std::set<unsigned> all;for(auto i:vertices)for(int b:m.vertices[i].bones)if(b>=0)all.insert(unsigned(b));
    covered&=scratch.spanBones(m,vertices)==std::vector<unsigned>(all.begin(),all.end());
   }
  }
  check(same,"part chunks keep triangle order, first-use numbering and winding across filters and reused slots");
  check(covered,"part chunks retain the same sorted unique bone lists in every upload span");
  Snapshot pose;pose.boneChanged={91,3,30,4};pose.allChanged=10;
  check(!spanNeedsUpload(30,pose,{1,2,3})&&spanNeedsUpload(29,pose,{1,2,3})&&
        spanNeedsUpload(9,pose,{1,3})&&spanNeedsUpload(91,pose,{4}),
        "an upload uses only its own slot stamp, the last complete change and that span's bones");
  Model smaller;smaller.vertices.resize(2);smaller.indices={1,0,1};
  auto all=[](unsigned){return true;};auto small=scratch.build(smaller,0,3,false,true,all);
  check(small.vertices==std::vector<unsigned>{1,0}&&small.indices==std::vector<unsigned short>{0,1,0},
        "a smaller model can reuse the lookup after a large model");
  auto refused=[&](unsigned count){try{scratch.build(smaller,0,count,false,true,all);}catch(const std::exception&){return true;}return false;};
  bool invalid=refused(2)&&refused(6);smaller.indices[0]=2;
  check(invalid&&refused(3),"an invalid range or index is refused even when a larger lookup is available");
 }
 std::atomic<int> jobs=0;parallelFor(16,1,[&](size_t a,size_t b){for(size_t i=a;i<b;i++)parallelFor(31,1,[&](size_t x,size_t y){jobs+=int(y-x);});});check(jobs==16*31,"nested task groups complete every chunk without lost wakeups");
 bool caught=false;try{parallelFor(50,1,[](size_t a,size_t){if(a==17)throw std::runtime_error("task error");});}catch(...){caught=true;}check(caught,"worker exceptions return across the frame barrier");
 std::vector<btVector3> reference;
 for(int fps:{60,30,120,144,240}){
  World host;auto handle=host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}});auto& p=host.get(handle);auto& rig=*p.sourceRig;
  auto submit=[&](double t,uint64_t frame){std::vector<btTransform> palette;btTransform drive(btQuaternion::getIdentity(),btVector3(float(t*12),0,0));for(auto& b:rig.bones)palette.push_back(drive*b.rest);p.submitPresentationPose(palette,t,frame);p.stepSource();};
  submit(0,1);auto initialResets=p.secondary->resets;unsigned between=0,smooth=0;btVector3 previousDisplay(0,0,0);
  for(int frame=1;frame<=fps*2;frame++){
   submit(double(frame)/fps,uint64_t(frame)+1);
   auto state=p.secondary->diagnostics()["bodyList"];for(auto& body:state)if(!body["follower"].get<bool>()){
    auto v=body["displayPosition"];btVector3 display(v[0],v[1],v[2]);
    if(frame>fps&&p.secondary->lastSteps==0){between++;if((display-previousDisplay).length()>1e-6)smooth++;}
    previousDisplay=display;break;
   }
  }
  if(fps>60)check(between>0&&smooth==between,"rendered secondary bodies continue moving between fixed physics ticks");
  check(p.secondary->ticks==121,"60 Hz simulation tick count is independent of render cadence");
  check(p.secondary->resets==initialResets&&p.secondary->dropped==0,"ordinary continuous movement neither resets nor drops simulation");
  double maximum=0;auto bodies=p.secondary->diagnostics()["bodyList"];
  for(size_t i=0;i<bodies.size();i++){auto v=bodies[i]["position"];btVector3 position(v[0],v[1],v[2]);if(fps==60)reference.push_back(position);else maximum=std::max(maximum,double((position-reference[i]).length()));}
  check(maximum<.002,"matched fixed-tick states agree across 30/60/120/144/240 FPS input schedules");
  double before=p.secondary->simulationTime;submit(2,10000);check(p.secondary->simulationTime==before,"repeated timestamps do not integrate or consume physics time");
  auto resetCount=p.secondary->resets;for(auto& t:p.sourcePose)t.getOrigin()+=btVector3(100,0,0);p.reset();check(p.secondary->dropped==0&&p.sourceError.empty()&&p.secondary->resets==resetCount+1&&!p.sourceTeleport&&p.secondary->resetReason=="manual","explicit reset clears history once and does not schedule a second reset");
 }
 {
  World host;auto handle=host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}});auto& p=host.get(handle);uint64_t frame=0;double t=0;
  auto submit=[&](double time,float offset=0){std::vector<btTransform> palette;btTransform drive(btQuaternion::getIdentity(),btVector3(float(time*12)+offset,0,0));for(auto& b:p.sourceRig->bones)palette.push_back(drive*b.rest);p.submitPresentationPose(palette,time,++frame);p.stepSource();};
  submit(0);auto resets=p.secondary->resets;
  const double intervals[]={.004,.011,.027,.19,.008,.016,.006};for(int i=0;i<150;i++){t+=intervals[i%7];submit(t);}
  for(int i=0;i<60;i++){t+=1./144;submit(t);}
  check(p.secondary->dropped==0&&p.secondary->resets==resets&&p.secondary->accumulator<1./60,"irregular frames and a short stall recover their complete simulation time");
  submit(t-1);check(p.secondary->resets==resets+1&&p.secondary->resetReason=="clock_rewind","clock rewinds reset the timeline explicitly");
  submit(t-.99,256);check(p.secondary->resets==resets+2&&p.secondary->resetReason=="teleport","teleporting resets secondary history once");
  // A marked jump below the 128-unit test (a motion's scene cut) is carried, not
  // simulated; the window opens at the next pose and a later unmarked jump is simulated.
  for(int i=1;i<=30;i++)submit(t-.99+i/60.,256);
  p.markTeleport(.05);submit(t-.99+31/60.,296);
  check(p.secondary->carries==1&&p.secondary->resets==resets+2&&p.secondary->dropped==0&&p.sourceError.empty(),"a marked jump below the teleport test is carried, not reset");
  for(int i=32;i<=60;i++)submit(t-.99+i/60.,296);
  auto carries=p.secondary->carries;submit(t-.99+61/60.,336);
  check(p.secondary->carries==carries&&p.secondary->resets==resets+2,"the mark window closes and an unmarked jump below 128 units is simulated");
 }
 // Stepped skeletons: a pose that only changes every fourth 240 Hz frame (a
 // 60 Hz networked update) is shown one update behind, interpolated, so the
 // driven pose moves every frame with even steps; a pose that changes every
 // frame passes through without delay; smoothing off keeps the steps.
 for(int variant=0;variant<3;variant++){
  World host;host.poseSmoothing=variant!=2;auto handle=host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0}});auto& p=host.get(handle);int root=p.sourceRig->bones[0].mmd;
  auto palette=[&](double time){std::vector<btTransform> out;btTransform drive(btQuaternion::getIdentity(),btVector3(float(time*24),0,0));for(auto& b:p.sourceRig->bones)out.push_back(drive*b.rest);return out;};
  uint64_t frame=0;std::vector<double> steps;btVector3 previous(0,0,0);
  for(int f=0;f<=480;f++){double t=f/240.,poseTime=variant==1?t:std::floor(f/4.)*4/240.;p.submitPresentationPose(palette(poseTime),t,++frame);p.stepSource();auto o=p.sourcePose[root].getOrigin();if(f>240)steps.push_back((o-previous).length());previous=o;}
  std::vector<double> sorted(steps);std::sort(sorted.begin(),sorted.end());double median=sorted[sorted.size()/2];unsigned still=0;double worst=0;
  for(double s:steps){if(s<1e-6)still++;worst=std::max(worst,std::abs(s-median));}
  std::cout<<"stepped-pose smoothing variant "<<variant<<": delay "<<p.presentationDelay*1000<<" ms, update interval "<<p.presentationUpdateInterval*1000<<" ms, still frames "<<still<<" of "<<steps.size()<<", worst step deviation "<<worst/std::max(1e-9,median)<<" of median\n";
  if(variant==0)check(still==0&&worst<.3*median&&p.presentationDelay>1./60&&p.presentationDelay<1.5/60,"a skeleton networked at 60 Hz is interpolated one update behind and moves evenly every frame");
  if(variant==1)check(still==0&&p.presentationDelay==0&&p.presentationSamples.size()>=2,"a skeleton that changes every frame passes through without delay");
  if(variant==2)check(still==steps.size()*3/4&&p.presentationDelay==0,"with smoothing off a 60 Hz skeleton keeps its steps");
  if(variant==0){p.markTeleport(0);double t=481/240.;p.submitPresentationPose(palette(t),t,++frame);p.stepSource();check(p.presentationDelay==0&&p.presentationSamples.empty(),"a marked pose is presented as it is, never blended with the poses before it");}
 }
 // Compare the optimized palette path against the original scalar definitions.
 World host;auto id=host.create(model,{{"backend","source"},{"secondaryCollision",0}});auto& p=host.get(id);p.secondary.reset();
 for(int mode=0;mode<5;mode++){
  for(auto& v:model->vertices){v.type=mode;v.bones={0,1,2,3};v.weights={.1f,.2f,.3f,.4f};if(mode==0)v.weights={1,0,0,0};if(mode==1||mode==3)v.weights={.3f,.7f,0,0};v.c={1,2,3};v.r0={2,0,1};v.r1={0,2,1};}model->invalidateSkinLayout();
  for(size_t i=0;i<p.skin.size();i++)p.skin[i]=btTransform(btQuaternion(btVector3(1,2,3).normalized(),float(i)*.17f),btVector3(float(i),2,-1));
  p.publish(0);double error=0,normalError=0;for(size_t i=0;i<model->vertices.size();i++){auto expected=p.placement*(toSource(skinPosition(model->vertices[i],p.skin))*p.scale)/Inch;auto& d=p.snapshot->vertices[i];error=std::max(error,double((expected-btVector3(d.x,d.y,d.z)).length()));auto normal=p.placement.getBasis()*toSource(skinNormal(model->vertices[i],p.skin));normal.normalize();normalError=std::max(normalError,double((normal-btVector3(d.nx,d.ny,d.nz)).length()));}
  check(error<1e-4&&normalError<1e-4,"optimized BDEF/SDEF/QDEF palette preserves scalar positions and normals");
 }
 // One group of each partial packet size. Padding must contribute neither
 // vertices nor bounds. Different normals and tangent signs expose swapped
 // lanes, and the UVs and colour sit directly between the fields written.
 {
  size_t at=0;
  for(int length=1;length<8;length++)for(int j=0;j<length;j++,at++){
   auto& v=model->vertices.at(at);v.type=NANOEM_MODEL_VERTEX_TYPE_BDEF2;
   v.bones={length%4,length/4,-1,-1};v.weights={.3f,.7f,0,0};
   v.position={float(at)*.25f+20,4,-2};
   v.normal=btVector3(.05f*float(at),1,.33f).normalized();
   model->tangents[at]=v.normal.cross(btVector3(1,0,0)).normalized();
   model->tangentSigns[at]=at%2?1.f:-1.f;
   v.uv={float(at)*.03f,.75f};v.uv1={.25f,float(at)};v.edge=float(at)*.125f;
  }
  model->invalidateSkinLayout();
  p.placement.setOrigin(btVector3(50,100,150));p.publish(1);
  const auto& s=*p.snapshot;
  btVector3 lo(BT_LARGE_FLOAT,BT_LARGE_FLOAT,BT_LARGE_FLOAT),hi=-lo;
  bool fields=true;
  for(size_t i=0;i<s.vertices.size();i++){
   const auto& d=s.vertices[i];const auto& v=model->vertices[i];
   btVector3 point(d.x,d.y,d.z);lo.setMin(point);hi.setMax(point);
   auto frame=skinFrame(v,p.skin,model->tangents[i]);
   auto normal=p.placement.getBasis()*toSource(frame.normal);
   auto tangent=p.placement.getBasis()*toSource(frame.tangent);
   tangent-=normal*normal.dot(tangent);tangent.normalize();
   fields&=(point-p.placement*(toSource(frame.position)*p.scale)/Inch).length()<.002f
        &&(btVector3(d.nx,d.ny,d.nz)-normal).length()<1e-5f
        &&(btVector3(d.tx,d.ty,d.tz)-tangent).length()<1e-5f
        &&d.tw==-model->tangentSigns[i]&&d.color==0xffffffffu&&d.u==v.uv[0]&&d.v==v.uv[1]
        &&d.extra0==v.uv1[0]&&d.extra1==v.uv1[1]&&d.edge==v.edge;
  }
  check(fields,"partial skinning packets preserve each vertex position, normal, tangent and static fields");
  check(s.minimum==lo&&s.maximum==hi,"skinning bounds contain the drawn points exactly without the padding");
 }
 shutdownJobs();std::cout<<checks<<" timing/scheduler checks passed\n";return 0;
 }catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";shutdownJobs();return 1;}}
